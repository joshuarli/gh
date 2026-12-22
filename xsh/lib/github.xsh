##! GitHub host selection, credentials and API request construction for the pure XSH gh.

use http

const GITHUB_COM = "github.com"
const GITHUB_LOCALHOST = "github.localhost"
const TENANCY_SUFFIX = ".ghe.com"
const OAUTH_SOURCE = "oauth_token"
const DEFAULT_SOURCE = "default"
const DEFAULT_GIT_PROTOCOL = "https"
const API_VERSION = "2022-11-28"
const USER_AGENT = "GitHub CLI xsh"
const DEFAULT_ACCEPT = "application/vnd.github.merge-info-preview+json, application/vnd.github.nebula-preview"
const DEFAULT_CONTENT_TYPE = "application/json; charset=utf-8"

## A token and where it came from, as gh reports it.
export type Credential = {token: Str, source: Str}

## Loaded gh configuration: the config directory, hosts.yml hosts in file order, and config.yml values.
export type Config = {dir: Str, hosts: Map[Any], order: List[Str], general: Map[Any]}

## A selected GitHub host and its optional API host override.
export type Client = {config: Config, host: Str, api_host: Str}

type NodeEntry = {key: Int, value: Int}
type ComposeNode = {
  column: Int,
  end_column: Int,
  end_line: Int,
  entries: List[NodeEntry],
  items: List[Int],
  kind: Str,
  line: Int,
  style: Str,
  text: Str,
}

pure table(value: Any) -> Map[Any]? {
  if value is Map[Any] {
    match value.require(Map[Any]) {
      Ok(found) => return found
      Err(_) => return null
    }
  }
  null
}

pure text_of(value: Any) -> Str? {
  if value is Str {
    match value.require(Str) {
      Ok(found) => return found
      Err(_) => return null
    }
  }
  null
}

pure field(map: Map[Any], key: Str) -> Any {
  if key in map { map.get(key) ?? null } else { null }
}

pure string_field(map: Map[Any], key: Str) -> Str? {
  text_of(field(map, key))
}

pure table_field(map: Map[Any], key: Str) -> Map[Any]? {
  table(field(map, key))
}

pure add_unique(items: List[Str], item: Str) -> List[Str] {
  if item in items { items } else { items + [item] }
}

pure last_dot(text: Str) -> Int {
  var at = text.find(".")
  var last = -1
  while at != null {
    last = at ?? -1
    at = text.find(".", start: last + 1)
  }
  last
}

## Normalize a hostname as the Go client does.
export pure normalize_host(host: Str) -> Str {
  let lower = host.lower()
  if lower.ends_with("." + GITHUB_COM) {
    return GITHUB_COM
  }
  if lower.ends_with("." + GITHUB_LOCALHOST) {
    return GITHUB_LOCALHOST
  }
  if lower.ends_with(TENANCY_SUFFIX) {
    let before = lower.byte_slice(0, length: lower.byte_len() - TENANCY_SUFFIX.byte_len())
    let dot = last_dot(before)
    if dot < 0 {
      return before + TENANCY_SUFFIX
    }
    return before.byte_slice(dot + 1, length: before.byte_len() - dot - 1) + TENANCY_SUFFIX
  }
  lower
}

## Whether a host is a GitHub Enterprise Server host.
export pure is_enterprise(host: Str) -> Bool {
  let normalized = normalize_host(host)
  normalized != GITHUB_COM and normalized != GITHUB_LOCALHOST and !normalized.ends_with(TENANCY_SUFFIX)
}

## Whether a host is a tenancy GitHub instance.
export pure is_tenancy(host: Str) -> Bool {
  normalize_host(host).ends_with(TENANCY_SUFFIX)
}

pure is_garage(host: Str) -> Bool {
  host.lower() == "garage.github.com"
}

## The REST API URL prefix for a host.
export pure rest_prefix(host: Str) -> Str {
  if is_garage(host) {
    return "https://" + host + "/api/v3/"
  }
  if is_enterprise(host) {
    return "https://" + host + "/api/v3/"
  }
  if host.lower() == GITHUB_LOCALHOST {
    return "http://api." + host + "/"
  }
  "https://api." + host + "/"
}

## The GraphQL endpoint for a host.
export pure graphql_endpoint(host: Str) -> Str {
  if is_garage(host) {
    return "https://" + host + "/api/graphql"
  }
  if is_enterprise(host) {
    return "https://" + host + "/api/graphql"
  }
  if host.lower() == GITHUB_LOCALHOST {
    return "http://api." + host + "/graphql"
  }
  "https://api." + host + "/graphql"
}

## Replace the authority of a URL, preserving its scheme, path and query.
export pure swap_host(raw_url: Str, new_host: Str) -> Str {
  if new_host == "" {
    return raw_url
  }
  let scheme = raw_url.find("://")
  if scheme == null {
    return raw_url
  }
  let start = (scheme ?? 0) + 3
  var end = raw_url.byte_len()
  for marker in ["/", "?", "#"] {
    let found = raw_url.find(marker, start: start)
    if found != null and (found ?? 0) < end {
      end = found ?? end
    }
  }
  raw_url.byte_slice(0, length: start) + new_host + raw_url.byte_slice(end, length: raw_url.byte_len() - end)
}

## The hostname of a URL without its port.
export pure url_hostname(url: Str) -> Str {
  let scheme = url.find("://")
  if scheme == null {
    return ""
  }
  let start = (scheme ?? 0) + 3
  var end = url.byte_len()
  for marker in ["/", "?", "#"] {
    let found = url.find(marker, start: start)
    if found != null and (found ?? 0) < end {
      end = found ?? end
    }
  }
  let authority = url.byte_slice(start, length: end - start)
  if authority.starts_with("[") {
    let close = authority.find("]")
    if close == null {
      return authority
    }
    return authority.byte_slice(1, length: (close ?? 0) - 1)
  }
  let colon = authority.find(":")
  if colon == null {
    return authority
  }
  authority.byte_slice(0, length: colon ?? authority.byte_len())
}

## The configured directory holding hosts.yml and config.yml.
export proc config_dir() [env] -> Str {
  let explicit = env.get("GH_CONFIG_DIR") ?? ""
  if explicit != "" {
    return explicit
  }
  let xdg = env.get("XDG_CONFIG_HOME") ?? ""
  if xdg != "" {
    return xdg + "/gh"
  }
  (env.get("HOME") ?? "") + "/.config/gh"
}

proc read_map(path: Path) [fs, error] -> Result[Map[Any], Error] {
  let empty: Map[Any] = {}
  if !path.exists()? {
    return Ok(empty)
  }
  let text = path.read_text()?
  if text.trim().is_empty() {
    return Ok(empty)
  }
  let decoded = yaml.decode(text)?
  if let found = table(decoded) {
    return Ok(found)
  }
  Ok(empty)
}

proc read_order(path: Path) [fs, error] -> Result[List[Str], Error] {
  if !path.exists()? {
    return Ok([])
  }
  let text = path.read_text()?
  if text.trim().is_empty() {
    return Ok([])
  }
  let docs = match yaml.compose(text) {
    Ok(found) => found
    Err(_) => { return Ok([]) }
  }
  if docs.is_empty() or docs[0].is_empty() {
    return Ok([])
  }
  let nodes = docs[0]
  let root = nodes[0]
  if root.kind != "mapping" {
    return Ok([])
  }
  Ok([nodes[item.key].text for item in root.entries])
}

## Load hosts.yml and config.yml from the configured directory.
export proc load_config() [env, fs, error] -> Result[Config, Error] {
  let dir = config_dir()
  let general = read_map(fp"{dir}/config.yml")?
  let hosts_path = fp"{dir}/hosts.yml"
  let document = read_map(hosts_path)?
  let order = read_order(hosts_path)?
  let hosts = document
  Ok(Config(dir:, hosts:, order:, general:))
}

## The configured git protocol for a host.
export pure git_protocol(config: Config, host: Str) -> Str {
  if let entry = table_at_host(config.hosts, host) {
    if let value = string_field(entry, "git_protocol") {
      if value != "" {
        return value
      }
    }
  }
  if let value = string_field(config.general, "git_protocol") {
    if value != "" {
      return value
    }
  }
  DEFAULT_GIT_PROTOCOL
}

pure table_at_host(hosts: Map[Any], host: Str) -> Map[Any]? {
  if host in hosts {
    return table(hosts.get(host) ?? null)
  }
  null
}

## The token for a host, from environment variables first and hosts.yml second.
export proc token_for_host(config: Config, host: Str) [env] -> Credential {
  let normalized = normalize_host(host)
  let github_group = normalized == GITHUB_COM or normalized == GITHUB_LOCALHOST or is_tenancy(normalized)
  if github_group {
    let gh = env.get("GH_TOKEN") ?? ""
    if gh != "" {
      return Credential(token: gh, source: "GH_TOKEN")
    }
    let github = env.get("GITHUB_TOKEN") ?? ""
    if github != "" {
      return Credential(token: github, source: "GITHUB_TOKEN")
    }
  } else {
    let ghe = env.get("GH_ENTERPRISE_TOKEN") ?? ""
    if ghe != "" {
      return Credential(token: ghe, source: "GH_ENTERPRISE_TOKEN")
    }
    let github_ghe = env.get("GITHUB_ENTERPRISE_TOKEN") ?? ""
    if github_ghe != "" {
      return Credential(token: github_ghe, source: "GITHUB_ENTERPRISE_TOKEN")
    }
  }
  if let entry = table_at_host(config.hosts, normalized) {
    if let token = string_field(entry, "oauth_token") {
      if token != "" {
        return Credential(token:, source: OAUTH_SOURCE)
      }
    }
    if let user = string_field(entry, "user") {
      if let users = table_field(entry, "users") {
        if let stored = table_at_host(users, user) {
          if let token = string_field(stored, "oauth_token") {
            if token != "" {
              return Credential(token:, source: OAUTH_SOURCE)
            }
          }
        }
      }
    }
  }
  Credential(token: "", source: DEFAULT_SOURCE)
}

## The stored token for one account of a host, from hosts.yml only.
export proc token_for_user(config: Config, host: Str, user: Str) -> Credential {
  if let entry = table_at_host(config.hosts, host) {
    if let users = table_field(entry, "users") {
      if let stored = table_at_host(users, user) {
        if let token = string_field(stored, "oauth_token") {
          if token != "" {
            return Credential(token:, source: OAUTH_SOURCE)
          }
        }
      }
    }
  }
  Credential(token: "", source: DEFAULT_SOURCE)
}

## The hosts gh knows, in the order auth status visits them.
export proc known_hosts(config: Config) [env] -> List[Str] {
  var hosts: List[Str] = []
  let gh_host = env.get("GH_HOST") ?? ""
  if gh_host != "" {
    hosts = add_unique(hosts, gh_host)
  }
  if token_for_host(config, GITHUB_COM).token != "" {
    hosts = add_unique(hosts, GITHUB_COM)
  }
  for host in config.order {
    hosts = add_unique(hosts, host)
  }
  hosts
}

## The default host when --hostname is omitted.
export proc default_host(config: Config) [env] -> Str {
  let gh_host = env.get("GH_HOST") ?? ""
  if gh_host != "" {
    return gh_host
  }
  if config.order.len() == 1 {
    return config.order[0]
  }
  GITHUB_COM
}

## The configured api_host for a host, or the empty string.
export pure api_host_for(config: Config, host: Str) -> Str {
  if let entry = table_at_host(config.hosts, host) {
    if let value = string_field(entry, "api_host") {
      return value
    }
  }
  ""
}

pure sorted(items: List[Str]) -> List[Str] {
  var out: List[Str] = []
  for item in items {
    var next: List[Str] = []
    var placed = false
    for existing in out {
      if !placed and item < existing {
        next = next + [item]
        placed = true
      }
      next = next + [existing]
    }
    if !placed {
      next = next + [item]
    }
    out = next
  }
  out
}

## The configured host whose api_host points at api_host.
export proc host_for_api_host(config: Config, api_host: Str) [env] -> Str? {
  if api_host == "" {
    return null
  }
  for host in sorted(known_hosts(config)) {
    let configured = api_host_for(config, host)
    if configured != "" and configured.lower() == api_host.lower() {
      return host
    }
  }
  null
}

## Build a client for a selected host, applying its configured api_host.
export proc client_for(config: Config, host: Str) -> Client {
  Client(config:, host:, api_host: api_host_for(config, host))
}

## Build the REST request URL for a path or absolute URL, applying api_host to relative paths.
export pure rest_url(client: Client, target: Str) -> Str {
  if "://" in target {
    return target
  }
  let prefix = rest_prefix(client.host)
  let trimmed = if target.starts_with("/") {
    target.byte_slice(1, length: target.byte_len() - 1)
  } else {
    target
  }
  swap_host(prefix + trimmed, client.api_host)
}

## Build the GraphQL request URL, applying api_host.
export pure graphql_url(client: Client) -> Str {
  swap_host(graphql_endpoint(client.host), client.api_host)
}

## The first value of a header, matched without regard to case.
export pure header_value(headers: List[http.Header], name: Str) -> Str? {
  let wanted = name.lower()
  for item in headers {
    if item.name.lower() == wanted {
      return item.value
    }
  }
  null
}

## Percent-encode one query component as Go's url.Values.Encode does.
export pure query_escape(text: Str) -> Str {
  let data = bytes.from_text(text)
  let hex = "0123456789ABCDEF"
  var out = ""
  for index in range(data.len()) {
    let value = data.byte_at(index) ?? 0
    let unreserved = (value >= 65 and value <= 90) or (value >= 97 and value <= 122) or (value >= 48 and value <= 57) or value == 45 or value == 95 or value == 46 or value == 126
    if unreserved {
      out += text.byte_slice(index, length: 1)
    } else if value == 32 {
      out += "+"
    } else {
      out += "%" + hex.byte_slice(value / 16, length: 1) + hex.byte_slice(value % 16, length: 1)
    }
  }
  out
}

pure query_pairs(key: Str, value: Any) -> List[Str] {
  if value is Str {
    return [query_escape(key) + "=" + query_escape(value.require(Str) ?? "")]
  }
  if value is Int {
    return [query_escape(key) + "=" + f"{value}"]
  }
  if value is Bool {
    return [query_escape(key) + "=" + (if value == true { "true" } else { "false" })]
  }
  if let list = table_list(value) {
    var pairs: List[Str] = []
    for item in list {
      pairs += query_pairs(key + "[]", item)
    }
    return pairs
  }
  if let nested = table(value) {
    var pairs: List[Str] = []
    for subkey in nested.keys() {
      pairs += query_pairs(subkey, nested.get(subkey) ?? null)
    }
    return pairs
  }
  [query_escape(key) + "="]
}

pure table_list(value: Any) -> List[Any]? {
  if value is List[Any] {
    match value.require(List[Any]) {
      Ok(found) => return found
      Err(_) => return null
    }
  }
  null
}

## Append parameters to a path as Go's url.Values.Encode writes them.
export pure add_query(path: Str, params: Map[Any]) -> Str {
  if params.is_empty() {
    return path
  }
  var pairs: List[Str] = []
  for key in params.keys() {
    pairs += query_pairs(key, params.get(key) ?? null)
  }
  let separator = if "?" in path { "&" } else { "?" }
  path + separator + pairs.join("&")
}

## Add per_page=100 for REST pagination unless the path or fields already set it.
export pure add_per_page(path: Str, params: Map[Any]) -> Str {
  if "per_page" in params {
    return path
  }
  let query_at = path.find("?")
  if query_at != null {
    let query = path.byte_slice((query_at ?? 0) + 1, length: path.byte_len() - (query_at ?? 0) - 1)
    for pair in query.split("&") {
      let equals = pair.find("=")
      let key = if equals == null { pair } else { pair.byte_slice(0, length: equals ?? 0) }
      let value = if equals == null { "" } else { pair.byte_slice((equals ?? 0) + 1, length: pair.byte_len() - (equals ?? 0) - 1) }
      if key == "per_page" and value != "" {
        return path
      }
    }
    return path + "&per_page=100"
  }
  path + "?per_page=100"
}

## Move GraphQL variables under a variables member, as gh api does.
export pure group_graphql_variables(params: Map[Any]) -> Map[Any] {
  var top: Map[Any] = {}
  var variables: Map[Any] = {}
  var has_variables = false
  for key in params.keys() {
    if key == "query" or key == "operationName" {
      top[key] = params.get(key) ?? null
    } else {
      variables[key] = params.get(key) ?? null
      has_variables = true
    }
  }
  if has_variables {
    top["variables"] = variables
  }
  top
}

## Serialize a JSON request body.
export pure json_bytes(value: Any) -> Result[Bytes, Error] {
  Ok(bytes.from_text(json.encode(value)?))
}

## Find the next-page URL in a Link header.
export pure link_next(headers: List[http.Header]) -> Str? {
  let value = header_value(headers, "Link") ?? ""
  var rest = value
  while true {
    let open = rest.find("<")
    if open == null {
      return null
    }
    let close = rest.find(">", start: (open ?? 0) + 1)
    if close == null {
      return null
    }
    let url = rest.byte_slice((open ?? 0) + 1, length: (close ?? 0) - (open ?? 0) - 1)
    let after = rest.byte_slice((close ?? 0) + 1, length: rest.byte_len() - (close ?? 0) - 1)
    let rel_at = after.find("rel=\"")
    if rel_at == null {
      let comma = after.find(",")
      if comma == null {
        return null
      }
      rest = after.byte_slice((comma ?? 0) + 1, length: after.byte_len() - (comma ?? 0) - 1)
      continue
    }
    let rel_start = (rel_at ?? 0) + 5
    let rel_end = after.find("\"", start: rel_start)
    if rel_end == null {
      return null
    }
    let rel = after.byte_slice(rel_start, length: (rel_end ?? 0) - rel_start)
    if rel == "next" {
      return url
    }
    let comma = after.find(",")
    if comma == null {
      return null
    }
    rest = after.byte_slice((comma ?? 0) + 1, length: after.byte_len() - (comma ?? 0) - 1)
  }
  null
}

pure find_cursor(value: Any) -> Str? {
  if let map = table(value) {
    if let page_info = table_field(map, "pageInfo") {
      let has_next = field(page_info, "hasNextPage")
      if has_next is Bool and has_next == true {
        if let cursor = string_field(page_info, "endCursor") {
          return cursor
        }
      }
    }
    for key in map.keys() {
      if let found = find_cursor(map.get(key) ?? null) {
        return found
      }
    }
  }
  if let list = table_list(value) {
    for item in list {
      if let found = find_cursor(item) {
        return found
      }
    }
  }
  null
}

## The GraphQL end cursor of a response page when hasNextPage is true.
export pure end_cursor(body: Bytes) -> Str {
  let text = body.utf8() ?? ""
  let decoded = match json.decode(text) {
    Ok(value) => value
    Err(_) => { return "" }
  }
  find_cursor(decoded) ?? ""
}

## Whether a Content-Type header denotes JSON.
export pure is_json_content_type(headers: List[http.Header]) -> Bool {
  let value = header_value(headers, "Content-Type") ?? ""
  rx"[/+]json(;|$)".matches(value)
}

## The timezone name sent in Time-Zone, matching gh's default headers.
export proc time_zone() [env, fs, error] -> Str {
  let configured = env.get("TZ") ?? ""
  if configured != "" {
    let trimmed = if configured.starts_with(":") { configured.byte_slice(1, length: configured.byte_len() - 1) } else { configured }
    if trimmed.starts_with("/") {
      let marker = trimmed.find("zoneinfo/")
      if marker != null {
        return trimmed.byte_slice((marker ?? 0) + 9, length: trimmed.byte_len() - (marker ?? 0) - 9)
      }
    }
    return trimmed
  }
  let timezone_path = Path("/etc/timezone")
  if timezone_path.exists()? {
    let text = timezone_path.read_text()?.trim()
    if text != "" {
      return text
    }
  }
  let localtime = Path("/etc/localtime")
    if localtime.exists()? {
    let resolved = localtime.resolve()
    let name = resolved.display()
    let marker = name.find("zoneinfo/")
    if marker != null {
      return name.byte_slice((marker ?? 0) + 9, length: name.byte_len() - (marker ?? 0) - 9)
    }
  }
  "UTC"
}

## Add default GitHub headers and the token for the request URL's host.
export proc authenticated_headers(config: Config, url: Str, headers: List[http.Header]) [env, fs, error] -> List[http.Header] {
  var out = headers + []
  let request_host = url_hostname(url)
  var token = token_for_host(config, request_host).token
  if token == "" {
    if let canonical = host_for_api_host(config, request_host) {
      token = token_for_host(config, canonical).token
    }
  }
  if token != "" and (header_value(out, "Authorization") ?? "") == "" {
    out = out + [http.Header(name: "Authorization", value: "token " + token)]
  }
  if (header_value(out, "User-Agent") ?? "") == "" {
    out = out + [http.Header(name: "User-Agent", value: USER_AGENT)]
  }
  if (header_value(out, "X-GitHub-Api-Version") ?? "") == "" {
    out = out + [http.Header(name: "X-GitHub-Api-Version", value: API_VERSION)]
  }
  if (header_value(out, "Content-Type") ?? "") == "" {
    out = out + [http.Header(name: "Content-Type", value: DEFAULT_CONTENT_TYPE)]
  }
  if (header_value(out, "Accept") ?? "") == "" {
    out = out + [http.Header(name: "Accept", value: DEFAULT_ACCEPT)]
  }
  if (header_value(out, "Time-Zone") ?? "") == "" {
    let zone = time_zone()
    if zone != "" {
      out = out + [http.Header(name: "Time-Zone", value: zone)]
    }
  }
  out
}

## Send one authenticated GitHub API request.
export proc send(client: Client, method: Str, url: Str, headers: List[http.Header], body: Bytes?) [env, fs, error, net, time] -> Result[http.Response, Error] {
  let prepared = authenticated_headers(client.config, url, headers)
  http.send(method, url, prepared, body, http.REQUEST_TIMEOUT)
}
