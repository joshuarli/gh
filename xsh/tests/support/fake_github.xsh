##! A recording HTTPS GitHub double for offline differential tests.

## A server failure.
error ServerError = Failed(message: Str)

type Header = {name: Str, value: Str}
type Head = {head: Str, rest: Bytes}
type Request = {method: Str, target: Str, headers: List[Header], body: Bytes}
type Bound = {host: Str, port: Int}

pure fail(message: Str) -> ServerError {
  ServerError.Failed(message:)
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

pure string_field(map: Map[Any], key: Str, fallback: Str) -> Str {
  text_of(field(map, key)) ?? fallback
}

pure int_field(map: Map[Any], key: Str, fallback: Int) -> Int {
  let value = field(map, key)
  if value is Int {
    match value.require(Int) {
      Ok(found) => return found
      Err(_) => return fallback
    }
  }
  fallback
}

pure bool_field(map: Map[Any], key: Str, fallback: Bool) -> Bool {
  let value = field(map, key)
  if value is Bool {
    match value.require(Bool) {
      Ok(found) => return found
      Err(_) => return fallback
    }
  }
  fallback
}

pure reason_for(status: Int) -> Str {
  if status == 200 { "OK" } else if status == 201 { "Created" } else if status == 204 { "No Content" } else if status == 301 { "Moved Permanently" } else if status == 302 { "Found" } else if status == 400 { "Bad Request" } else if status == 401 { "Unauthorized" } else if status == 403 { "Forbidden" } else if status == 404 { "Not Found" } else if status == 422 { "Unprocessable Entity" } else if status == 500 { "Internal Server Error" } else if status == 502 { "Bad Gateway" } else if status == 503 { "Service Unavailable" } else { "Status" }
}

pure hex_value(text: Str) -> Int {
  if text.byte_len() != 1 {
    return -1
  }
  let at = bytes.from_text(text).byte_at(0) ?? 0
  if at >= 48 and at <= 57 {
    at - 48
  } else if at >= 97 and at <= 102 {
    at - 87
  } else if at >= 65 and at <= 70 {
    at - 55
  } else {
    -1
  }
}

pure parse_hex(text: Str) -> Int? {
  if text == "" {
    return null
  }
  var value = 0
  for i in range(text.byte_len()) {
    let digit = hex_value(text.byte_slice(i, length: 1))
    if digit < 0 {
      return null
    }
    value = value * 16 + digit
  }
  value
}

pure expand_tokens(text: Str, urls: List[Str], hosts: List[Str], ports: List[Int]) -> Str {
  var out = text
  for i in range(urls.len()) {
    out = out.replace("{{url" + f"{i}" + "}}", with: urls[i])
    out = out.replace("{{host" + f"{i}" + "}}", with: hosts[i])
    out = out.replace("{{port" + f"{i}" + "}}", with: f"{ports[i]}")
  }
  if !urls.is_empty() {
    out = out.replace("{{base}}", with: urls[0])
  }
  out
}

proc more(peer: TcpConnection, buffer: Bytes) [net, time, error] -> Result[Bytes, Error] {
  let chunk = peer.recv(4096, timeout: 5s)?
  if chunk.is_empty() {
    return Err(fail("connection closed before the request was complete"))
  }
  Ok(bytes.concat([buffer, chunk]))
}

pure header_value(headers: List[Header], name: Str) -> Str? {
  let wanted = name.lower()
  for item in headers {
    if item.name.lower() == wanted {
      return item.value
    }
  }
  null
}

proc read_head(peer: TcpConnection) [net, time, error] -> Result[Head, Error] {
  var data = b""
  while true {
    let marker = data.find(b"\r\n\r\n")
    if marker != null {
      let end = marker ?? 0
      let head_bytes = data[..end]
      let rest = data[end + 4..]
      let text = match head_bytes.utf8() {
        Ok(found) => found
        Err(_) => { return Err(fail("request head is not UTF-8")) }
      }
      return Ok(Head(head: text, rest:))
    }
    if data.len() > 131072 {
      return Err(fail("request head is too large"))
    }
    data = more(peer, data)?
  }
  Err(fail("unreachable"))
}

proc read_chunked(peer: TcpConnection, initial: Bytes) [net, time, error] -> Result[Bytes, Error] {
  var buffer = initial
  var body = b""
  while true {
    while buffer.find(b"\r\n") == null {
      buffer = more(peer, buffer)?
    }
    let line_end = buffer.find(b"\r\n") ?? 0
    let line_text = buffer[..line_end].utf8() ?? ""
    let size_text = line_text.split(";")[0].trim()
    let size = parse_hex(size_text) ?? -1
    if size < 0 {
      return Err(fail(f"invalid chunk size: {size_text}"))
    }
    buffer = buffer[line_end + 2..]
    if size == 0 {
      while true {
        while buffer.find(b"\r\n") == null {
          buffer = more(peer, buffer)?
        }
        let trailer_end = buffer.find(b"\r\n") ?? 0
        if trailer_end == 0 {
          return Ok(body)
        }
        buffer = buffer[trailer_end + 2..]
      }
    }
    while buffer.len() < size + 2 {
      buffer = more(peer, buffer)?
    }
    body = bytes.concat([body, buffer[..size]])
    buffer = buffer[size + 2..]
  }
  Ok(body)
}

proc read_request(peer: TcpConnection) [net, time, error] -> Result[Request, Error] {
  let head = read_head(peer)?
  let lines = head.head.split("\r\n")
  if lines.is_empty() {
    return Err(fail("empty request head"))
  }
  let start = lines[0].fields()
  if start.len() < 2 {
    return Err(fail(f"malformed request line: {lines[0]}"))
  }
  var headers: List[Header] = []
  for line in lines[1..] {
    if line == "" {
      continue
    }
    let colon = line.find(":")
    if colon == null {
      continue
    }
    let name = line.byte_slice(0, length: colon ?? 0)
    let value = line.byte_slice((colon ?? 0) + 1, length: line.byte_len() - (colon ?? 0) - 1).trim()
    headers = headers + [Header(name:, value:)]
  }
  let encoding = header_value(headers, "Transfer-Encoding") ?? ""
  var body = b""
  if "chunked" in encoding.lower() {
    body = read_chunked(peer, head.rest)?
  } else {
    let raw_length = header_value(headers, "Content-Length") ?? "0"
    let length = match raw_length.trim().parse_int() {
      Ok(found) => found
      Err(_) => { return Err(fail(f"invalid Content-Length: {raw_length}")) }
    }
    var buffer = head.rest
    while buffer.len() < length {
      buffer = more(peer, buffer)?
    }
    body = buffer[..length]
  }
  Ok(Request(method: start[0], target: start[1], headers:, body:))
}

proc append_log(log_path: Path, round: Int, request: Request) [fs, error] -> Result[Unit, Error] {
  let record = {
    round: round,
    method: request.method,
    target: request.target,
    headers: [Header(name: item.name, value: item.value) for item in request.headers],
    body: request.body.utf8() ?? "",
  }
  let existing = if log_path.exists()? { log_path.read_text()? } else { "" }
  log_path.write(existing + json.encode(record)? + "\n")?
  Ok(())
}

proc serve(spec_path: Path, ready_path: Path, log_path: Path) [fs, net, time, error] -> Result[Unit, Error] {
  let spec_text = spec_path.read_text()?
  let decoded = match json.decode(spec_text) {
    Ok(value) => value
    Err(error) => { return Err(fail(f"invalid spec: {error.message}")) }
  }
  let spec = if let found = as_map(decoded) {
    found
  } else {
    return Err(fail("spec must be an object"))
  }
  var listen_hosts: List[Str] = []
  if let raw_listeners = as_list(field(spec, "listeners")) {
    for item in raw_listeners {
      listen_hosts = listen_hosts + [text_of(item) ?? "127.0.0.1"]
    }
  }
  if listen_hosts.is_empty() {
    listen_hosts = ["127.0.0.1"]
  }
  var listeners: List[TcpListener] = []
  var bound: List[Bound] = []
  var urls: List[Str] = []
  var hosts: List[Str] = []
  var ports: List[Int] = []
  for host in listen_hosts {
    let listener = net.listen(host, 0)?
    listeners = listeners + [listener]
    let port = listener.port
    bound = bound + [Bound(host:, port:)]
    hosts = hosts + [host]
    ports = ports + [port]
    urls = urls + [f"https://{host}:{port}"]
  }
  let info = {listeners: bound, urls: urls, ports: ports}
  let staging = Path(f"{ready_path}.new")
  staging.write(json.encode(info)?)?
  staging.rename(to: ready_path, overwrite: true)?
  let exchanges = if let found = as_list(field(spec, "exchanges")) {
    found
  } else {
    let none: List[Any] = []
    none
  }
  let rounds = int_field(spec, "rounds", 1)
  let cert_chain = p"tests/fixtures/tls/leaf.pem"
  let key = p"tests/fixtures/tls/leaf.key"
  for round in range(rounds) {
    for item in exchanges {
      let exchange = if let found = as_map(item) {
        found
      } else {
        return Err(fail("exchange must be an object"))
      }
      let listener_index = int_field(exchange, "listener", 0)
      if listener_index < 0 or listener_index >= listeners.len() {
        return Err(fail(f"exchange names listener {listener_index}"))
      }
      let drop = bool_field(exchange, "drop", false)
      let status = int_field(exchange, "status", 200)
      let reason = string_field(exchange, "reason", reason_for(status))
      let response_body_text = expand_tokens(string_field(exchange, "body", ""), urls, hosts, ports)
      let response_body = bytes.from_text(response_body_text)
      var response_headers: List[Header] = []
      if let raw_headers = as_list(field(exchange, "headers")) {
        for pair_value in raw_headers {
          if let pair = as_list(pair_value) {
            if pair.len() == 2 {
              let name = text_of(pair[0]) ?? ""
              let value = expand_tokens(text_of(pair[1]) ?? "", urls, hosts, ports)
              if name.lower() != "content-length" and name.lower() != "connection" {
                response_headers = response_headers + [Header(name:, value:)]
              }
            }
          }
        }
      }
      with peer = listeners[listener_index].accept(timeout: 20s)? {
        peer.tls_accept(cert_chain:, key:, timeout: 5s)?
        let request = read_request(peer)?
        append_log(log_path, round, request)?
        if !drop {
          let outgoing_body = if request.method == "HEAD" { b"" } else { response_body }
          var head = f"HTTP/1.1 {status} {reason}\r\n"
          for header in response_headers {
            head += f"{header.name}: {header.value}\r\n"
          }
          head += f"Content-Length: {outgoing_body.len()}\r\nConnection: close\r\n\r\n"
          let response_bytes = bytes.concat([bytes.from_text(head), outgoing_body])
          peer.send(response_bytes, timeout: 5s)?
        }
      }
    }
  }
  Ok(())
}

proc main(...argv: List[Str]) [fs, net, process, time, error] {
  if argv.len() != 3 {
    eprint "usage: fake_github.xsh SPEC READY LOG"
    exit 2
  }
  match serve(Path(argv[0]), Path(argv[1]), Path(argv[2])) {
    Ok(_) => exit 0
    Err(error) => {
      eprint f"fake_github: {error.message}"
      exit 1
    }
  }
}
