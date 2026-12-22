##! Repository selection from GH_REPO, git remotes and the current branch.

use github

## A repository target.
export type Repo = {owner: Str, repo: Str, host: Str}

## A repository cannot be resolved or parsed.
export error RepoError = Failed(message: Str)

pure fail(message: Str) -> RepoError {
  RepoError.Failed(message:)
}

pure strip_git(name: Str) -> Str {
  if name.ends_with(".git") {
    name.byte_slice(0, length: name.byte_len() - 4)
  } else {
    name
  }
}

pure url_repo(raw: Str) -> Repo? {
  var host = ""
  var path = ""
  let scheme = raw.find("://")
  if scheme != null {
    let after = raw.byte_slice((scheme ?? 0) + 3, length: raw.byte_len() - (scheme ?? 0) - 3)
    let slash = after.find("/")
    if slash == null {
      return null
    }
    let authority = after.byte_slice(0, length: slash ?? after.byte_len())
    let at = authority.find("@")
    host = if at == null { authority } else { authority.byte_slice((at ?? 0) + 1, length: authority.byte_len() - (at ?? 0) - 1) }
    path = after.byte_slice((slash ?? 0) + 1, length: after.byte_len() - (slash ?? 0) - 1)
  } else {
    let colon = raw.find(":")
    if colon == null {
      return null
    }
    let left = raw.byte_slice(0, length: colon ?? raw.byte_len())
    let at = left.find("@")
    host = if at == null { left } else { left.byte_slice((at ?? 0) + 1, length: left.byte_len() - (at ?? 0) - 1) }
    path = raw.byte_slice((colon ?? 0) + 1, length: raw.byte_len() - (colon ?? 0) - 1)
  }
  if host == "" or "/" in host {
    return null
  }
  let pieces = path.trim().split("/")
  if pieces.len() != 2 {
    return null
  }
  let owner = pieces[0]
  let name = strip_git(pieces[1])
  if owner == "" or name == "" {
    return null
  }
  Repo(owner:, repo: name, host: host)
}

## Parse OWNER/REPO, HOST/OWNER/REPO or a repository URL.
export pure parse(value: Str, fallback_host: Str) -> Result[Repo, Error] {
  let trimmed = value.trim()
  if trimmed == "" {
    return Err(fail("expected the \"[HOST/]OWNER/REPO\" format, got empty value"))
  }
  if "://" in trimmed or trimmed.starts_with("git@") {
    if let parsed = url_repo(trimmed) {
      return Ok(parsed)
    }
    return Err(fail(f"expected the \"[HOST/]OWNER/REPO\" format, got {trimmed}"))
  }
  let pieces = trimmed.split("/")
  if pieces.len() == 2 and pieces[0] != "" and pieces[1] != "" {
    return Ok(Repo(owner: pieces[0], repo: strip_git(pieces[1]), host: fallback_host))
  }
  if pieces.len() == 3 and pieces[0] != "" and pieces[1] != "" and pieces[2] != "" {
    return Ok(Repo(owner: pieces[1], repo: strip_git(pieces[2]), host: pieces[0]))
  }
  Err(fail(f"expected the \"[HOST/]OWNER/REPO\" format, got {trimmed}"))
}

pure remotes_from_git(output: Str) -> List[Repo] {
  var names: List[Str] = []
  var urls: Map[Str] = {}
  for line in output.split("\n") {
    let trimmed = line.trim()
    if trimmed == "" {
      continue
    }
    let parts = trimmed.fields()
    if parts.len() < 3 or parts[2] != "(fetch)" {
      continue
    }
    let name = parts[0]
    let url = parts[1]
    if name not in names {
      names = names + [name]
    }
    urls = urls.set(name, url)
  }
  var ordered: List[Repo] = []
  for preferred in ["upstream", "github", "origin"] {
    if preferred in names {
      if let parsed = url_repo(urls.get(preferred) ?? "") {
        ordered = ordered + [parsed]
      }
    }
  }
  for name in names {
    if name not in ["upstream", "github", "origin"] {
      if let parsed = url_repo(urls.get(name) ?? "") {
        ordered = ordered + [parsed]
      }
    }
  }
  ordered
}

## Resolve the base repository from GH_REPO or the current git checkout.
export proc base() [env, process, error] -> Result[Repo, Error] {
  let override = env.get("GH_REPO") ?? ""
  if override != "" {
    let fallback = env.get("GH_HOST") ?? ""
    return parse(override, if fallback != "" { fallback } else { "github.com" })
  }
  let captured = try run.capture --text --timeout=10s git remote -v
  match captured {
    Ok(found) => {
      if !found.status.ok {
        return Err(fail("no git remotes found"))
      }
      let remotes = remotes_from_git(found.stdout)
      if remotes.is_empty() {
        return Err(fail("no git remotes found"))
      }
      Ok(remotes[0])
    }
    Err(_) => Err(fail("no git remotes found"))
  }
}

## The branch checked out in the current git checkout.
export proc branch() [env, process, error] -> Result[Str, Error] {
  if (env.get("GH_REPO") ?? "") != "" {
    return Err(fail("unable to determine an appropriate value for the 'branch' placeholder"))
  }
  let captured = try run.capture --text --timeout=10s git symbolic-ref --quiet HEAD
  match captured {
    Ok(found) => {
      if !found.status.ok {
        return Err(fail("could not determine current branch: not on any branch"))
      }
      let first = found.stdout.trim().split("\n")[0]
      if first.starts_with("refs/heads/") {
        return Ok(first.byte_slice(11, length: first.byte_len() - 11))
      }
      Ok(first)
    }
    Err(_) => Err(fail("could not determine current branch"))
  }
}
