##! The `gh api` command.

use cli_args
use github
use http
use jq
use repo

## A failure in `gh api` that exits 1 after printing its message.
export error ApiFailure = Failed(message: Str)

type Step = {name: Str, index: Int}
type Lookup = {present: Bool, value: Any}
type MagicValue = {value: Any, is_null: Bool}
type ErrorBody = {body: Bytes, message: Str}
type Spec = {keystack: List[Str], key: Str, raw_value: Str, has_value: Bool}

pure fail(message: Str) -> ApiFailure {
  ApiFailure.Failed(message:)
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

pure as_list(value: Any) -> List[Any]? {
  if value is List[Any] {
    match value.require(List[Any]) {
      Ok(found) => return found
      Err(_) => return null
    }
  }
  null
}

pure is_list_value(value: Any) -> Bool {
  if let _ = as_list(value) {
    return true
  }
  false
}

pure key_step(name: Str) -> Step {
  Step(name:, index: 0)
}

pure index_step(index: Int) -> Step {
  Step(name: "", index:)
}

pure path_lookup(tree: Any, path: List[Step]) -> Lookup {
  if path.is_empty() {
    return Lookup(present: true, value: tree)
  }
  let head = path[0]
  let rest = path[1..]
  if let map = as_map(tree) {
    if head.name == "" {
      return Lookup(present: false, value: null)
    }
    if head.name in map {
      return path_lookup(map.get(head.name) ?? null, rest)
    }
    return Lookup(present: false, value: null)
  }
  if let list = as_list(tree) {
    if head.name != "" {
      return Lookup(present: false, value: null)
    }
    if head.index < 0 or head.index >= list.len() {
      return Lookup(present: false, value: null)
    }
    return path_lookup(list[head.index], rest)
  }
  Lookup(present: false, value: null)
}

pure path_set(tree: Any, path: List[Step], value: Any) -> Any {
  if path.is_empty() {
    return value
  }
  let head = path[0]
  let rest = path[1..]
  if let map = as_map(tree) {
    let child = if head.name in map { map.get(head.name) ?? null } else { null }
    return map.set(head.name, path_set(child, rest, value))
  }
  if let list = as_list(tree) {
    let updated = path_set(list[head.index], rest, value)
    return list[0..head.index] + [updated] + list[head.index + 1..]
  }
  tree
}

pure insert_field(root: Map[Any], keystack: List[Str], value: Any, value_is_null: Bool) -> Result[Map[Any], Error] {
  var tree: Any = root
  var cursor: List[Step] = []
  var is_array = false
  var subkey = ""
  for key in keystack {
    if key == "" {
      is_array = true
      continue
    }
    if subkey != "" {
      let move = if is_array {
        add_slice(tree, cursor, subkey, key)?
      } else {
        add_map(tree, cursor, subkey)?
      }
      tree = move.tree
      cursor = move.cursor
      is_array = false
    }
    subkey = key
  }
  if is_array {
    let list_path = cursor + [key_step(subkey)]
    let found = path_lookup(tree, list_path)
    if value_is_null {
      let empty_list: List[Any] = []
      tree = path_set(tree, list_path, empty_list)
    } else if !found.present {
      let items: List[Any] = [value]
      tree = path_set(tree, list_path, items)
    } else if let list = as_list(found.value) {
      tree = path_set(tree, list_path, list + [value])
    } else {
      return Err(fail(f"expected array type under \"{subkey}\""))
    }
  } else {
    let field_path = cursor + [key_step(subkey)]
    if path_lookup(tree, field_path).present {
      return Err(fail(f"unexpected override existing field under \"{subkey}\""))
    }
    tree = path_set(tree, field_path, value)
  }
  if let result = as_map(tree) {
    return Ok(result)
  }
  Ok(root)
}

type Move = {tree: Any, cursor: List[Step]}

pure add_map(tree: Any, cursor: List[Step], key: Str) -> Result[Move, Error] {
  let path = cursor + [key_step(key)]
  let found = path_lookup(tree, path)
  if !found.present {
    let fresh: Map[Any] = {}
    return Ok(Move(tree: path_set(tree, path, fresh), cursor: path))
  }
  if let _ = as_map(found.value) {
    return Ok(Move(tree:, cursor: path))
  }
  Err(fail(f"expected map type under \"{key}\""))
}

pure add_slice(tree: Any, cursor: List[Step], prevkey: Str, newkey: Str) -> Result[Move, Error] {
  let list_path = cursor + [key_step(prevkey)]
  let found = path_lookup(tree, list_path)
  if !found.present {
    let fresh: Map[Any] = {}
    let items: List[Any] = [fresh]
    return Ok(Move(tree: path_set(tree, list_path, items), cursor: list_path + [index_step(0)]))
  }
  if let list = as_list(found.value) {
    if list.is_empty() {
      let fresh: Map[Any] = {}
      let items: List[Any] = [fresh]
      return Ok(Move(tree: path_set(tree, list_path, items), cursor: list_path + [index_step(0)]))
    }
    let last_at = list.len() - 1
    if let last = as_map(list[last_at]) {
      let existing_item: Any = last.get(newkey) ?? null
      let reuse = !(newkey in last) or is_list_value(existing_item)
      if reuse {
        return Ok(Move(tree:, cursor: list_path + [index_step(last_at)]))
      }
    }
    let fresh: Map[Any] = {}
    return Ok(Move(tree: path_set(tree, list_path, list + [fresh]), cursor: list_path + [index_step(last_at + 1)]))
  }
  Err(fail(f"expected array type under \"{prevkey}\""))
}

pure parse_spec(f: Str) -> Result[Spec, Error] {
  var keystack: List[Str] = []
  var key_start_at = 0
  var value_index = 0
  for i in range(f.byte_len()) {
    let ch = f.byte_slice(i, length: 1)
    if ch == "[" {
      if key_start_at == 0 {
        keystack = keystack + [f.byte_slice(0, length: i)]
      }
      key_start_at = i + 1
    } else if ch == "]" {
      keystack = keystack + [f.byte_slice(key_start_at, length: i - key_start_at)]
    } else if ch == "=" {
      if key_start_at == 0 {
        keystack = keystack + [f.byte_slice(0, length: i)]
      }
      value_index = i + 1
      break
    }
  }
  if keystack.is_empty() {
    return Err(fail(f"invalid key: \"{f}\""))
  }
  let key = f
  if value_index == 0 {
    if keystack[keystack.len() - 1] != "" {
      return Err(fail(f"field \"{key}\" requires a value separated by an '=' sign"))
    }
    return Ok(Spec(keystack:, key:, raw_value: "", has_value: false))
  }
  Ok(Spec(
    keystack:,
    key: f.byte_slice(0, length: value_index - 1),
    raw_value: f.byte_slice(value_index, length: f.byte_len() - value_index),
    has_value: true,
  ))
}

proc fill_placeholders(value: Str) [env, process, error] -> Result[Str, Error] {
  let pattern = rx"(\:(owner|repo|branch)\b|\{[a-z]+\})"
  let matches = pattern.find(value)
  var out = ""
  var from = 0
  var failure: Error? = null
  for found in matches {
    out += value.byte_slice(from, length: found.start - from)
    let token = found.text
    let name = if token.starts_with(":") {
      token.byte_slice(1, length: token.byte_len() - 1)
    } else {
      token.byte_slice(1, length: token.byte_len() - 2)
    }
    var replacement = token
    if name == "owner" or name == "repo" {
      match repo.base() {
        Ok(found_repo) => {
          replacement = if name == "owner" { found_repo.owner } else { found_repo.repo }
        }
        Err(error) => {
          failure = error
        }
      }
    } else if name == "branch" {
      match repo.branch() {
        Ok(found_branch) => {
          replacement = found_branch
        }
        Err(error) => {
          failure = error
        }
      }
    }
    out += replacement
    from = found.end
  }
  out += value.byte_slice(from, length: value.byte_len() - from)
  if let error = failure {
    return Err(error)
  }
  Ok(out)
}

proc magic_value(raw: Str) [env, fs, io, process, error] -> Result[MagicValue, Error] {
  if raw.starts_with("@") {
    let name = raw.byte_slice(1, length: raw.byte_len() - 1)
    let content = if name == "-" {
      let bytes = io.stdin_bytes()?
      match bytes.utf8() {
        Ok(text) => text
        Err(_) => { return Err(fail("standard input is not valid UTF-8")) }
      }
    } else {
      Path(name).read_text()?
    }
    return Ok(MagicValue(value: content, is_null: false))
  }
  if rx"^[+-]?[0-9]+$".matches(raw) {
    let normalized = if raw.starts_with("+") {
      raw.byte_slice(1, length: raw.byte_len() - 1)
    } else {
      raw
    }
    match normalized.parse_int() {
      Ok(number) => { return Ok(MagicValue(value: number, is_null: false)) }
      Err(_) => {}
    }
  }
  if raw == "true" {
    return Ok(MagicValue(value: true, is_null: false))
  }
  if raw == "false" {
    return Ok(MagicValue(value: false, is_null: false))
  }
  if raw == "null" {
    return Ok(MagicValue(value: null, is_null: true))
  }
  let expanded = fill_placeholders(raw)?
  Ok(MagicValue(value: expanded, is_null: false))
}

proc parse_fields(parsed: cli_args.ApiArgs) [env, fs, io, process, error] -> Result[Map[Any], Error] {
  var params: Map[Any] = {}
  for field in parsed.raw_fields {
    let spec = parse_spec(field)?
    let value: Any = if spec.has_value { spec.raw_value } else { null }
    params = insert_field(params, spec.keystack, value, !spec.has_value)?
  }
  for field in parsed.magic_fields {
    let spec = parse_spec(field)?
    var value: Any = null
    var is_null = true
    if spec.has_value {
      let magic = match magic_value(spec.raw_value) {
        Ok(found) => found
        Err(cause) => {
          return Err(fail(f"error parsing \"{spec.key}\" value: {cause.message}"))
        }
      }
      value = magic.value
      is_null = magic.is_null
    }
    params = insert_field(params, spec.keystack, value, is_null)?
  }
  Ok(params)
}

pure parse_error_response(body: Bytes, status: Int) -> Result[ErrorBody, Error] {
  let text = match body.utf8() {
    Ok(found) => found
    Err(_) => { return Err(fail("invalid character in JSON response")) }
  }
  let decoded = match json.decode(text) {
    Ok(value) => value
    Err(cause) => { return Err(fail(f"invalid JSON response: {cause.message}")) }
  }
  let map = as_map(decoded) ?? {}
  let message = if "message" in map {
    match map.get("message") ?? null {
      text_value is Str => text_value.require(Str) ?? ""
      else => ""
    }
  } else {
    ""
  }
  let errors_raw = map.get("errors") ?? null
  if errors_raw is Str {
    let string_error = errors_raw.require(Str) ?? ""
    if string_error != "" {
      if message != "" {
        return Ok(ErrorBody(body:, message: f"{string_error} ({message})"))
      }
      return Ok(ErrorBody(body:, message: string_error))
    }
  }
  if message != "" {
    return Ok(ErrorBody(body:, message: f"{message} (HTTP {status})"))
  }
  if let errors = as_list(errors_raw) {
    var messages: List[Str] = []
    for item in errors {
      if item is Str {
        messages = messages + [item.require(Str) ?? ""]
      } else if let object = as_map(item) {
        let object_message: Any = object.get("message") ?? null
        if object_message is Str {
          messages = messages + [object_message.require(Str) ?? ""]
        }
      }
    }
    if !messages.is_empty() {
      return Ok(ErrorBody(body:, message: messages.join("\n")))
    }
  }
  Ok(ErrorBody(body:, message: ""))
}

proc read_input_file(name: Str) [fs, io, error] -> Result[Bytes, Error] {
  if name == "-" {
    return Ok(io.stdin_bytes()?)
  }
  Ok(Path(name).read_bytes()?)
}

pure method_title(method: Str) -> Str {
  let lower = method.lower()
  if lower == "get" { "Get" } else if lower == "post" { "Post" } else if lower == "patch" { "Patch" } else if lower == "put" { "Put" } else if lower == "delete" { "Delete" } else if lower == "head" { "Head" } else if lower == "options" { "Options" } else { method }
}

pure transport_message(method: Str, url: Str, failure: Error) -> Str {
  f"{method_title(method)} \"{url}\": {failure.message}"
}

pure canonical_header_name(name: Str) -> Str {
  let lower = name.lower()
  var parts: List[Str] = []
  for part in lower.split("-") {
    if part == "" {
      parts = parts + [part]
    } else {
      parts = parts + [part.byte_slice(0, length: 1).upper() + part.byte_slice(1, length: part.byte_len() - 1)]
    }
  }
  parts.join("-")
}

pure header_lines(headers: List[http.Header], status: Int, reason: Str) -> Bytes {
  var grouped: Map[Str, List[Str]] = {}
  for item in headers {
    let name = canonical_header_name(item.name)
    if name == "Status" {
      continue
    }
    let existing = if name in grouped { grouped.get(name) ?? [] } else { [] }
    grouped = grouped.set(name, existing + [item.value])
  }
  var out = f"HTTP/1.1 {status} {reason}\n"
  for name in grouped.keys() {
    out += f"{name}: {(grouped.get(name) ?? []).join(", ")}\r\n"
  }
  out += "\r\n"
  bytes.from_text(out)
}

pure input_headers(raw: List[Str]) -> Result[List[http.Header], Error> {
  var out: List[http.Header] = []
  for header in raw {
    let colon = header.find(":")
    if colon == null {
      return Err(fail(f"header \"{header}\" requires a value separated by ':'"))
    }
    let name = header.byte_slice(0, length: colon ?? 0)
    let value = header.byte_slice((colon ?? 0) + 1, length: header.byte_len() - (colon ?? 0) - 1).trim()
    if name.lower() == "content-length" {
      match value.parse_int() {
        Ok(_) => {}
        Err(_) => { return Err(fail(f"invalid Content-Length header: {value}")) }
      }
      continue
    }
    out = out + [http.Header(name:, value:)]
  }
  Ok(out)
}

pure ensure_header(headers: List[http.Header], name: Str, value: Str) -> List[http.Header] {
  if (github.header_value(headers, name) ?? "") == "" {
    return headers + [http.Header(name:, value:)]
  }
  headers
}

proc execute(parsed: cli_args.ApiArgs) [env, fs, io, process, net, time, error] -> Result[Int, Error] {
  let config = github.load_config()?
  let params = parse_fields(parsed)?
  let is_graphql = parsed.endpoint == "graphql"
  let filled_path = match fill_placeholders(parsed.endpoint) {
    Ok(found) => found
    Err(error) => { return Err(fail(f"unable to expand placeholder in path: {error.message}")) }
  }
  let input_given = parsed.input_file != null and parsed.input_file != ""
  var method = parsed.method
  if !parsed.method_passed and (!params.is_empty() or input_given) {
    method = "POST"
  }
  method = method.upper()
  let host = if parsed.hostname_passed {
    parsed.hostname ?? ""
  } else {
    github.default_host(config)
  }
  let client = github.client_for(config, host)
  let base_headers = match input_headers(parsed.headers) {
    Ok(found) => found
    Err(error) => { return Err(error) }
  }
  var current_path = if parsed.paginate and !is_graphql {
    github.add_per_page(filled_path, params)
  } else {
    filled_path
  }
  var input_body: Bytes? = null
  if input_given {
    input_body = read_input_file(parsed.input_file ?? "")?
    current_path = github.add_query(current_path, params)
  }
  var current_params = params
  var body_as_params = !input_given and !params.is_empty()
  var has_next = true
  var is_first = true
  var slurp_started = false
  var result_code = 0
  if parsed.paginate and parsed.slurp and !parsed.silent {
    io.write_stdout_bytes(b"[")?
    slurp_started = true
  }
  while has_next {
    let url = if is_graphql {
      let base = github.graphql_url(client)
      if method == "GET" and body_as_params {
        github.add_query(base, current_params)
      } else {
        base
      }
    } else {
      let base = github.rest_url(client, current_path)
      if method == "GET" and body_as_params {
        github.add_query(base, current_params)
      } else {
        base
      }
    }
    var body: Bytes? = null
    var body_is_json = false
    if input_given and is_first {
      body = input_body ?? b""
    } else if body_as_params {
      if method == "GET" {
        body = null
      } else {
        let payload = if is_graphql {
          github.group_graphql_variables(current_params)
        } else {
          current_params
        }
        body = github.json_bytes(payload)?
        body_is_json = true
      }
    }
    var headers = base_headers
    if body_is_json {
      headers = ensure_header(headers, "Content-Type", "application/json; charset=utf-8")
    }
    headers = ensure_header(headers, "Accept", "*/*")
    let response = match github.send(client, method, url, headers, body) {
      Ok(found) => found
      Err(failure) => { return Err(fail(transport_message(method, url, failure))) }
    }
    var next_path: Str? = null
    if !is_graphql {
      next_path = github.link_next(response.headers)
      has_next = next_path != null
      if next_path != null {
        current_path = next_path ?? current_path
      }
      body_as_params = false
    }
    let page_is_last = !has_next
    if parsed.include {
      io.write_stdout_bytes(header_lines(response.headers, response.status, response.reason))?
    }
    var page_body: Bytes = b""
    var server_error = ""
    var is_json = github.is_json_content_type(response.headers)
    if response.status != 204 {
      var display = response.body
      if is_json and (is_graphql or response.status >= 400) and method != "HEAD" {
        let parsed_error = match parse_error_response(response.body, response.status) {
          Ok(found) => found
          Err(error) => { return Err(error) }
        }
        display = parsed_error.body
        server_error = parsed_error.message
      }
      page_body = display
      let is_graphql_paginate = is_json and response.status == 200 and parsed.paginate and is_graphql
      if parsed.jq != null and server_error == "" {
        let filtered = match jq.apply(parsed.jq ?? "", display) {
          Ok(found) => found
          Err(error) => { return Err(error) }
        }
        if !parsed.silent {
          io.write_stdout_bytes(filtered)?
        }
      } else if !parsed.silent {
        if is_json and parsed.paginate and !parsed.slurp and !is_graphql_paginate and !parsed.include {
          io.write_stdout_bytes(paginated_rest_body(page_body, is_first, page_is_last))?
        } else {
          io.write_stdout_bytes(page_body)?
        }
      }
      if server_error == "" and response.status > 299 {
        server_error = f"HTTP {response.status}"
      }
      if server_error != "" {
        io.write_stderr(f"gh: {server_error}\n")?
        result_code = 1
        break
      }
      if parsed.paginate and is_graphql and is_json and response.status == 200 {
        let cursor = github.end_cursor(response.body)
        if cursor == "" {
          has_next = false
        } else {
          has_next = true
          current_params = current_params.set("endCursor", cursor)
        }
      }
    } else {
      if is_graphql {
        has_next = false
      }
    }
    is_first = false
    if !parsed.paginate {
      break
    }
    if has_next and parsed.include {
      io.write_stdout_bytes(b"\n")?
    }
    if has_next and parsed.slurp and !parsed.silent {
      io.write_stdout_bytes(b",")?
    }
  }
  if parsed.paginate and parsed.slurp and !parsed.silent {
    io.write_stdout_bytes(b"]")?
  }
  Ok(result_code)
}

pure paginated_rest_body(body: Bytes, is_first: Bool, is_last: Bool) -> Bytes {
  var data = body
  if !is_first and data.len() > 0 and data.byte_at(0) == 91 {
    if data.len() > 1 and data.byte_at(1) == 93 {
      data = bytes.concat([b" ", data[1..]])
    } else {
      data = bytes.concat([b",", data[1..]])
    }
  }
  if !is_last and data.len() > 0 and data.byte_at(data.len() - 1) == 93 {
    data = data[..data.len() - 1]
  }
  data
}

## Run `gh api` with the arguments after the command name.
export proc run_command(argv: List[Str]) [env, fs, io, process, net, time, error] -> Int {
  let parsed = match cli_args.parse_api(argv) {
    Ok(found) => found
    Err(error) => {
      eprint $error.message
      return 1
    }
  }
  if parsed.help {
    print (cli_args.api_help())
    return 0
  }
  match execute(parsed) {
    Ok(code) => code
    Err(error) => {
      eprint $error.message
      1
    }
  }
}
