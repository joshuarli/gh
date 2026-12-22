##! Command-line parsing for the commands in this slice.

## A command line that cannot be used as written.
export error ArgsError = Invalid(message: Str)

## Parsed `gh api` arguments.
export type ApiArgs = {
  hostname: Str?,
  hostname_passed: Bool,
  method: Str,
  method_passed: Bool,
  endpoint: Str,
  raw_fields: List[Str],
  magic_fields: List[Str],
  headers: List[Str],
  input_file: Str?,
  include: Bool,
  paginate: Bool,
  slurp: Bool,
  silent: Bool,
  jq: Str?,
  help: Bool,
}

## Parsed `gh auth token` arguments.
export type TokenArgs = {hostname: Str?, user: Str?, no_refresh: Bool, help: Bool}

## Parsed `gh auth status` arguments.
export type StatusArgs = {hostname: Str?, show_token: Bool, active: Bool, no_refresh: Bool, help: Bool}

const API_USAGE = "usage: gh api <endpoint> [--hostname HOST] [-X METHOD] [-f key=value] [-F key=value] [-H key:value] [--input FILE] [-i] [--paginate] [--slurp] [--jq FILTER] [--silent]"

const AUTH_USAGE = "usage: gh auth {token,status} --hostname HOST [--show-token] [--active] [--no-refresh]"

## The help text for `gh api`.
export pure api_help() -> Str {
  API_USAGE
}

## The help text for `gh auth`.
export pure auth_help() -> Str {
  AUTH_USAGE
}

pure flag_error(message: Str) -> ArgsError {
  ArgsError.Invalid(message:)
}

type LongSplit = {name: Str, inline: Str?}

pure long_split(word: Str) -> LongSplit {
  let equals = word.find("=")
  if equals == null {
    return {name: word, inline: null}
  }
  {
    name: word.byte_slice(0, length: equals ?? 0),
    inline: word.byte_slice((equals ?? 0) + 1, length: word.byte_len() - (equals ?? 0) - 1),
  }
}

## Parse the arguments after `gh api`.
export pure parse_api(argv: List[Str]) -> Result[ApiArgs, ArgsError] {
  var hostname: Str? = null
  var hostname_passed = false
  var method = "GET"
  var method_passed = false
  var raw_fields: List[Str] = []
  var magic_fields: List[Str] = []
  var headers: List[Str] = []
  var input_file: Str? = null
  var include = false
  var paginate = false
  var slurp = false
  var silent = false
  var jq: Str? = null
  var help = false
  var positionals: List[Str] = []
  var i = 0
  while i < argv.len() {
    let word = argv[i]
    i += 1
    if word == "--" {
      while i < argv.len() {
        positionals = positionals + [argv[i]]
        i += 1
      }
      break
    }
    if word.starts_with("--") {
      let split = long_split(word)
      let name = split.name
      let inline = split.inline
      if name == "--hostname" or name == "--method" or name == "--field" or name == "--raw-field" or name == "--header" or name == "--input" or name == "--jq" {
        var value = ""
        if inline != null {
          value = inline ?? ""
        } else {
          if i >= argv.len() {
            return Err(flag_error(f"flag needs an argument: {name}"))
          }
          value = argv[i]
          i += 1
        }
        if name == "--hostname" {
          hostname = value
          hostname_passed = true
        } else if name == "--method" {
          method = value
          method_passed = true
        } else if name == "--field" {
          magic_fields = magic_fields + [value]
        } else if name == "--raw-field" {
          raw_fields = raw_fields + [value]
        } else if name == "--header" {
          headers = headers + [value]
        } else if name == "--input" {
          input_file = value
        } else if name == "--jq" {
          jq = value
        }
        continue
      }
      if name == "--include" or name == "--paginate" or name == "--slurp" or name == "--silent" or name == "--help" {
        if inline != null {
          return Err(flag_error(f"flag {name} does not take a value"))
        }
        if name == "--include" {
          include = true
        } else if name == "--paginate" {
          paginate = true
        } else if name == "--slurp" {
          slurp = true
        } else if name == "--silent" {
          silent = true
        } else {
          help = true
        }
        continue
      }
      return Err(flag_error(f"unknown flag: {name}"))
    }
    if word.starts_with("-") and word.byte_len() > 1 {
      let flag = word.byte_slice(0, length: 2)
      let attached = if word.byte_len() > 2 {
        word.byte_slice(2, length: word.byte_len() - 2)
      } else {
        null
      }
      if flag == "-X" or flag == "-F" or flag == "-f" or flag == "-H" or flag == "-q" {
        var value = ""
        if attached != null {
          value = attached ?? ""
        } else {
          if i >= argv.len() {
            return Err(flag_error(f"flag needs an argument: {flag}"))
          }
          value = argv[i]
          i += 1
        }
        if flag == "-X" {
          method = value
          method_passed = true
        } else if flag == "-F" {
          magic_fields = magic_fields + [value]
        } else if flag == "-f" {
          raw_fields = raw_fields + [value]
        } else if flag == "-H" {
          headers = headers + [value]
        } else {
          jq = value
        }
        continue
      }
      if word == "-i" {
        include = true
        continue
      }
      if word == "-h" {
        help = true
        continue
      }
      return Err(flag_error(f"unknown shorthand flag: {flag}"))
    }
    positionals = positionals + [word]
  }
  if help {
    return Ok(ApiArgs(hostname:, hostname_passed:, method:, method_passed:, endpoint: "", raw_fields:, magic_fields:, headers:, input_file:, include:, paginate:, slurp:, silent:, jq:, help: true))
  }
  if positionals.len() != 1 {
    if positionals.is_empty() {
      return Err(flag_error("accepts 1 arg(s), received 0"))
    }
    return Err(flag_error(f"accepts 1 arg(s), received {positionals.len()}"))
  }
  if hostname_passed {
    let host = hostname ?? ""
    if host.trim().is_empty() {
      return Err(flag_error("error parsing `--hostname`: a value is required"))
    }
    if "/" in host or ":" in host {
      return Err(flag_error("error parsing `--hostname`: invalid hostname"))
    }
  }
  let endpoint = positionals[0]
  if paginate and !rx"^[gG][eE][tT]$".matches(method) and endpoint != "graphql" {
    return Err(flag_error("the `--paginate` option is not supported for non-GET requests"))
  }
  if paginate and input_file != null and input_file != "" {
    return Err(flag_error("the `--paginate` option is not supported with `--input`"))
  }
  let has_jq = jq != null and jq != ""
  if slurp {
    if has_jq {
      return Err(flag_error("the `--slurp` option is not supported with `--jq` or `--template`"))
    }
    if !paginate {
      return Err(flag_error("`--paginate` required when passing `--slurp`"))
    }
  }
  if silent and has_jq {
    return Err(flag_error("only one of `--template`, `--jq`, `--silent`, or `--verbose` may be used"))
  }
  Ok(ApiArgs(
    hostname:,
    hostname_passed:,
    method:,
    method_passed:,
    endpoint:,
    raw_fields:,
    magic_fields:,
    headers:,
    input_file:,
    include:,
    paginate:,
    slurp:,
    silent:,
    jq: if has_jq { jq } else { null },
    help: false,
  ))
}

## Parse the arguments after `gh auth token`.
export pure parse_token(argv: List[Str]) -> Result[TokenArgs, ArgsError] {
  var hostname: Str? = null
  var user: Str? = null
  var no_refresh = false
  var help = false
  var positionals: List[Str] = []
  var i = 0
  while i < argv.len() {
    let word = argv[i]
    i += 1
    if word == "--" {
      while i < argv.len() {
        positionals = positionals + [argv[i]]
        i += 1
      }
      break
    }
    if word.starts_with("--") {
      let split = long_split(word)
      let name = split.name
      let inline = split.inline
      if name == "--hostname" or name == "--user" {
        var value = ""
        if inline != null {
          value = inline ?? ""
        } else {
          if i >= argv.len() {
            return Err(flag_error(f"flag needs an argument: {name}"))
          }
          value = argv[i]
          i += 1
        }
        if name == "--hostname" {
          hostname = value
        } else {
          user = value
        }
        continue
      }
      if name == "--no-refresh" or name == "--help" {
        if inline != null {
          return Err(flag_error(f"flag {name} does not take a value"))
        }
        if name == "--no-refresh" {
          no_refresh = true
        } else {
          help = true
        }
        continue
      }
      if name == "--secure-storage" {
        return Err(flag_error("unsupported flag: --secure-storage (the system keyring is not used)"))
      }
      return Err(flag_error(f"unknown flag: {name}"))
    }
    if word.starts_with("-") and word.byte_len() > 1 {
      let flag = word.byte_slice(0, length: 2)
      let attached = if word.byte_len() > 2 {
        word.byte_slice(2, length: word.byte_len() - 2)
      } else {
        null
      }
      if flag == "-h" or flag == "-u" {
        var value = ""
        if attached != null {
          value = attached ?? ""
        } else {
          if i >= argv.len() {
            return Err(flag_error(f"flag needs an argument: {flag}"))
          }
          value = argv[i]
          i += 1
        }
        if flag == "-h" {
          hostname = value
        } else {
          user = value
        }
        continue
      }
      return Err(flag_error(f"unknown shorthand flag: {flag}"))
    }
    positionals = positionals + [word]
  }
  if help {
    return Ok(TokenArgs(hostname:, user:, no_refresh:, help: true))
  }
  if !positionals.is_empty() {
    return Err(flag_error(f"accepts 0 arg(s), received {positionals.len()}"))
  }
  Ok(TokenArgs(hostname:, user:, no_refresh:, help: false))
}

## Parse the arguments after `gh auth status`.
export pure parse_status(argv: List[Str]) -> Result[StatusArgs, ArgsError] {
  var hostname: Str? = null
  var show_token = false
  var active = false
  var no_refresh = false
  var help = false
  var positionals: List[Str] = []
  var i = 0
  while i < argv.len() {
    let word = argv[i]
    i += 1
    if word == "--" {
      while i < argv.len() {
        positionals = positionals + [argv[i]]
        i += 1
      }
      break
    }
    if word.starts_with("--") {
      let split = long_split(word)
      let name = split.name
      let inline = split.inline
      if name == "--hostname" {
        if inline != null {
          hostname = inline
        } else {
          if i >= argv.len() {
            return Err(flag_error("flag needs an argument: --hostname"))
          }
          hostname = argv[i]
          i += 1
        }
        continue
      }
      if name == "--show-token" or name == "--active" or name == "--no-refresh" or name == "--help" {
        if inline != null {
          return Err(flag_error(f"flag {name} does not take a value"))
        }
        if name == "--show-token" {
          show_token = true
        } else if name == "--active" {
          active = true
        } else if name == "--no-refresh" {
          no_refresh = true
        } else {
          help = true
        }
        continue
      }
      return Err(flag_error(f"unknown flag: {name}"))
    }
    if word.starts_with("-") and word.byte_len() > 1 {
      let flag = word.byte_slice(0, length: 2)
      let attached = if word.byte_len() > 2 {
        word.byte_slice(2, length: word.byte_len() - 2)
      } else {
        null
      }
      if flag == "-h" {
        if attached != null {
          hostname = attached
        } else {
          if i >= argv.len() {
            return Err(flag_error("flag needs an argument: -h"))
          }
          hostname = argv[i]
          i += 1
        }
        continue
      }
      if word == "-t" {
        show_token = true
        continue
      }
      if word == "-a" {
        active = true
        continue
      }
      return Err(flag_error(f"unknown shorthand flag: {flag}"))
    }
    positionals = positionals + [word]
  }
  if help {
    return Ok(StatusArgs(hostname:, show_token:, active:, no_refresh:, help: true))
  }
  if !positionals.is_empty() {
    return Err(flag_error(f"accepts 0 arg(s), received {positionals.len()}"))
  }
  Ok(StatusArgs(hostname:, show_token:, active:, no_refresh:, help: false))
}
