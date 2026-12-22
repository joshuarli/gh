##! The `gh auth token` and `gh auth status` commands.

use cli_args
use github
use http

## A failure in `gh auth` that exits 1 after printing its message.
export error AuthFailure = Failed(message: Str)

type Entry = {
  state: Str,
  active: Bool,
  host: Str,
  login: Str,
  token_source: Str,
  token: Str,
  scopes: Str,
  git_protocol: Str,
  error: Str,
}

pure as_map(value: Any) -> Map[Any]? {
  if value is Map[Any] {
    match value.require(Map[Any]) {
      Ok(found) => return found
      Err(_) => return null
    }
  }
  null
}

pure text_field(map: Map[Any], key: Str) -> Str {
  if key in map {
    let value = map.get(key) ?? null
    if value is Str {
      return value.require(Str) ?? ""
    }
  }
  ""
}

pure token_writeable(source: Str) -> Bool {
  !source.ends_with("_TOKEN")
}

pure token_refreshable(token: Str, source: Str) -> Bool {
  token != "" and !source.ends_with("_TOKEN") and token.starts_with("gho_")
}

pure stars(count: Int) -> Str {
  var out = ""
  for _ in range(count) {
    out += "*"
  }
  out
}

pure mask_token(token: Str) -> Str {
  for prefix in ["github_pat_", "ghp_", "gho_", "ghu_", "ghs_", "ghr_"] {
    if token.starts_with(prefix) {
      return prefix + stars(token.byte_len() - prefix.byte_len())
    }
  }
  stars(token.byte_len())
}

pure expect_scopes(token: Str) -> Bool {
  token.starts_with("ghp_") or token.starts_with("gho_")
}

pure display_scopes_list(scopes: Str) -> Str {
  if scopes.trim() == "" {
    return "none"
  }
  let items = ["'" + item.trim() + "'" for item in scopes.split(",")]
  items.join(", ")
}

pure missing_scopes(scopes: Str) -> List[Str] {
  if scopes == "" {
    return []
  }
  var found: List[Str] = []
  for item in scopes.split(",") {
    found = found + [item.trim()]
  }
  var missing: List[Str] = []
  if "repo" not in found {
    missing = missing + ["repo"]
  }
  if "read:org" not in found and "write:org" not in found and "admin:org" not in found {
    missing = missing + ["read:org"]
  }
  missing
}

pure transport_message(method: Str, url: Str, failure: Error) -> Str {
  let lower = method.lower()
  let title = if lower == "get" { "Get" } else if lower == "post" { "Post" } else { method }
  f"{title} \"{url}\": {failure.message}"
}

pure http_error_text(response: http.Response, url: Str) -> Str {
  let at = if response.effective_url != "" { response.effective_url } else { url }
  var message = ""
  if github.is_json_content_type(response.headers) {
    let body_text = response.body.utf8() ?? ""
    match json.decode(body_text) {
      Ok(decoded) => {
        if let map = as_map(decoded) {
          message = text_field(map, "message")
          if message == "" {
            let errors_value = map.get("errors") ?? null
            match errors_value {
              text_value is Str => {
                message = text_value.require(Str) ?? ""
              }
              list_value is List[Any] => {
                let items = list_value.require(List[Any]) ?? []
                var messages: List[Str] = []
                for item in items {
                  if let object = as_map(item) {
                    let object_message = text_field(object, "message")
                    if object_message != "" {
                      messages = messages + [object_message]
                    }
                  } else if item is Str {
                    messages = messages + [item.require(Str) ?? ""]
                  }
                }
                message = messages.join("\n")
              }
              else => {}
            }
          }
        }
      }
      Err(_) => {}
    }
  } else {
    message = f"{response.status} {response.reason}"
  }
  if message == "" {
    return f"HTTP {response.status} ({at})"
  }
  if "\n" in message {
    let first = message.split("\n")[0]
    return f"HTTP {response.status}: {first} ({at})\n" + message.split("\n")[1..].join("\n")
  }
  f"HTTP {response.status}: {message} ({at})"
}

proc fetch_login(config: github.Config, hostname: Str) [env, fs, net, time, error] -> Result[Str, Error] {
  let client = github.client_for(config, hostname)
  let url = github.graphql_url(client)
  let query = "{\"query\":\"query UserCurrent{viewer{login}}\"}\n"
  let headers = [
    http.Header(name: "Content-Type", value: "application/json"),
    http.Header(name: "Graphql-Features", value: "merge_queue"),
  ]
  let response = match github.send(client, "POST", url, headers, bytes.from_text(query)) {
    Ok(found) => found
    Err(failure) => { return Err(AuthFailure.Failed(message: transport_message("POST", url, failure))) }
  }
  if response.status != 200 {
    let body_text = response.body.utf8() ?? ""
    return Err(AuthFailure.Failed(message: f"non-200 OK status code: {response.status} {response.reason} body: \"{body_text}\""))
  }
  let text = response.body.utf8() ?? ""
  let decoded = match json.decode(text) {
    Ok(value) => value
    Err(error) => { return Err(AuthFailure.Failed(message: error.message), cause: error) }
  }
  if let map = as_map(decoded) {
    if let data = as_map(map.get("data") ?? null) {
      if let viewer = as_map(data.get("viewer") ?? null) {
        let login = text_field(viewer, "login")
        if login != "" {
          return Ok(login)
        }
      }
    }
    let errors_value = map.get("errors") ?? null
    match errors_value {
      list_value is List[Any] => {
        let items = list_value.require(List[Any]) ?? []
        var messages: List[Str] = []
        for item in items {
          if let object = as_map(item) {
            let message = text_field(object, "message")
            if message != "" {
              messages = messages + [message]
            }
          }
        }
        if !messages.is_empty() {
          return Err(AuthFailure.Failed(message: "GraphQL: " + messages.join(", ")))
        }
      }
      else => {}
    }
  }
  Err(AuthFailure.Failed(message: "GraphQL: viewer login was not returned"))
}

proc scope_token(config: github.Config, hostname: Str, token: Str) [env, fs, net, time, error] -> Result[Str, Error] {
  let client = github.client_for(config, hostname)
  let url = github.rest_url(client, "")
  let headers = [http.Header(name: "Authorization", value: "token " + token)]
  let response = match github.send(client, "GET", url, headers, null) {
    Ok(found) => found
    Err(failure) => { return Err(AuthFailure.Failed(message: transport_message("GET", url, failure))) }
  }
  if response.status != 200 {
    return Err(AuthFailure.Failed(message: http_error_text(response, url)))
  }
  Ok(github.header_value(response.headers, "X-OAuth-Scopes") ?? "")
}

proc build_entry(config: github.Config, hostname: Str, git_protocol: Str, active: Bool, credential: github.Credential, username: Str) [env, fs, net, time, error] -> Entry {
  let source = if credential.source == "oauth_token" {
    f"{config.dir}/hosts.yml"
  } else {
    credential.source
  }
  var login = username
  var entry = Entry(
    state: "success",
    active:,
    host: hostname,
    login: username,
    token_source: source,
    token: credential.token,
    scopes: "",
    git_protocol:,
    error: "",
  )
  if !token_writeable(credential.source) {
    match fetch_login(config, hostname) {
      Ok(found) => {
        login = found
        entry = Entry(
          state: "success",
          active:,
          host: hostname,
          login: found,
          token_source: source,
          token: credential.token,
          scopes: "",
          git_protocol:,
          error: "",
        )
      }
      Err(failure) => {
        return Entry(
          state: "error",
          active:,
          host: hostname,
          login: "",
          token_source: source,
          token: credential.token,
          scopes: "",
          git_protocol:,
          error: failure.message,
        )
      }
    }
  }
  match scope_token(config, hostname, credential.token) {
    Ok(scopes) => Entry(
      state: "success",
      active:,
      host: hostname,
      login:,
      token_source: source,
      token: credential.token,
      scopes:,
      git_protocol:,
      error: "",
    )
    Err(failure) => Entry(
      state: "error",
      active:,
      host: hostname,
      login:,
      token_source: source,
      token: credential.token,
      scopes: "",
      git_protocol:,
      error: failure.message,
    )
  }
}

pure active_user(config: github.Config, hostname: Str) -> Str {
  if hostname in config.hosts {
    if let map = as_map(config.hosts.get(hostname) ?? null) {
      return text_field(map, "user")
    }
  }
  ""
}

pure users_for_host(config: github.Config, hostname: Str) -> List[Str] {
  if hostname in config.hosts {
    if let map = as_map(config.hosts.get(hostname) ?? null) {
      if "users" in map {
        if let users = as_map(map.get("users") ?? null) {
          return users.keys()
        }
      }
    }
  }
  []
}

pure render_entry(entry: Entry, show_token: Bool) -> Str {
  let token_text = if show_token { entry.token } else { mask_token(entry.token) }
  let active_text = if entry.active { "true" } else { "false" }
  var out = ""
  if entry.state == "success" {
    out += f"  ✓ Logged in to {entry.host} account {entry.login} ({entry.token_source})\n"
    out += f"  - Active account: {active_text}\n"
    out += f"  - Git operations protocol: {entry.git_protocol}\n"
    out += f"  - Token: {token_text}\n"
    if expect_scopes(entry.token) {
      out += f"  - Token scopes: {display_scopes_list(entry.scopes)}\n"
      let missing = missing_scopes(entry.scopes)
      if !missing.is_empty() {
        out += f"  ! Missing required token scopes: {display_scopes_list(missing.join(","))}\n"
        out += f"  - To request missing scopes, run: gh auth refresh -h {entry.host}\n"
      }
    }
  } else {
    if entry.login != "" {
      out += f"  X Failed to log in to {entry.host} account {entry.login} ({entry.token_source})\n"
    } else {
      out += f"  X Failed to log in to {entry.host} using token ({entry.token_source})\n"
    }
    out += f"  - Active account: {active_text}\n"
    out += f"  - The token in {entry.token_source} is invalid.\n"
    if token_writeable(entry.token_source) {
      let instruction = if token_refreshable(entry.token, entry.token_source) {
        f"gh auth refresh -h {entry.host}"
      } else {
        f"gh auth login -h {entry.host}"
      }
      out += f"  - To re-authenticate, run: {instruction}\n"
      out += f"  - To forget about this account, run: gh auth logout -h {entry.host} -u {entry.login}\n"
    }
    if entry.error != "" {
      out += f"  - Error: {entry.error}\n"
    }
  }
  out
}

## Run `gh auth token` with the arguments after `token`.
export proc token_command(argv: List[Str]) [env, fs, io, error] -> Int {
  let parsed = match cli_args.parse_token(argv) {
    Ok(found) => found
    Err(error) => {
      eprint $error.message
      return 1
    }
  }
  if parsed.help {
    print (cli_args.auth_help())
    return 0
  }
  let config = match github.load_config() {
    Ok(found) => found
    Err(error) => {
      eprint $error.message
      return 1
    }
  }
  let requested_host = parsed.hostname ?? ""
  let hostname = if requested_host != "" {
    requested_host
  } else {
    github.default_host(config)
  }
  let user = parsed.user ?? ""
  var credential = github.Credential(token: "", source: "default")
  if user != "" {
    credential = github.token_for_user(config, hostname, user)
  } else {
    credential = github.token_for_host(config, hostname)
  }
  if credential.token == "" {
    var message = f"no oauth token found for {hostname}"
    if user != "" {
      message += f" account {user}"
    }
    eprint $message
    return 1
  }
  io.write_stdout_bytes(bytes.from_text(credential.token + "\n"))?
  0
}

## Run `gh auth status` with the arguments after `status`.
export proc status_command(argv: List[Str]) [env, fs, io, net, time, error] -> Int {
  let parsed = match cli_args.parse_status(argv) {
    Ok(found) => found
    Err(error) => {
      eprint $error.message
      return 1
    }
  }
  if parsed.help {
    print (cli_args.auth_help())
    return 0
  }
  let config = match github.load_config() {
    Ok(found) => found
    Err(error) => {
      eprint $error.message
      return 1
    }
  }
  let hostnames = github.known_hosts(config)
  if hostnames.is_empty() {
    eprint "You are not logged into any GitHub hosts. To log in, run: gh auth login"
    return 1
  }
  let filter = parsed.hostname ?? ""
  if filter != "" and filter not in hostnames {
    eprint f"You are not logged into any accounts on {filter}"
    return 1
  }
  var sections: List[Str] = []
  var failed = false
  for hostname in hostnames {
    if filter != "" and filter != hostname {
      continue
    }
    let git_protocol = github.git_protocol(config, hostname)
    let active_cred = github.token_for_host(config, hostname)
    var active_user_name = ""
    if token_writeable(active_cred.source) {
      active_user_name = active_user(config, hostname)
    }
    var entries: List[Entry] = []
    let active_entry = build_entry(config, hostname, git_protocol, true, active_cred, active_user_name)
    entries = entries + [active_entry]
    if active_entry.state != "success" {
      failed = true
    }
    if !parsed.active {
      for username in users_for_host(config, hostname) {
        if username == active_user_name {
          continue
        }
        let credential = github.token_for_user(config, hostname, username)
        let entry = build_entry(config, hostname, git_protocol, false, credential, username)
        entries = entries + [entry]
        if entry.state != "success" {
          failed = true
        }
      }
    }
    var section = f"{hostname}\n"
    for index, entry in entries {
      if index > 0 {
        section += "\n"
      }
      section += render_entry(entry, parsed.show_token)
    }
    sections = sections + [section]
  }
  let text = sections.join("\n")
  if failed {
    io.write_stderr_bytes(bytes.from_text(text))?
    1
  } else {
    io.write_stdout_bytes(bytes.from_text(text))?
    0
  }
}
