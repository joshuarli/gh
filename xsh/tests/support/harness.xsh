##! Differential test harness: run one argv through the Go oracle and the XSH gh against the same recorded exchanges.

## A harness failure.
export error CaseError = Failed(message: Str)

## A parsed request header.
export type HeaderRecord = {name: Str, value: Str}

## One request the fake server recorded.
export type RequestRecord = {method: Str, target: Str, headers: List[HeaderRecord], body: Str}

## One client's complete result.
export type Outcome = {exit: Int, stdout: Bytes, stderr: Bytes, requests: List[RequestRecord]}

## One differential case.
export type CaseSpec = {
  fixture: Str,
  argv: List[Str],
  env: Map[Str, Str] = {},
  hosts: Str = "",
  config_yml: Str = "",
  files: Map[Str, Str] = {},
  stdin: Bytes = b"",
  stderr_mode: Str = "exact",
  expect_exit: Int? = null,
  stdout_contains: List[Str] = [],
  stderr_contains: List[Str] = [],
  label: Str = "",
}

type Bound = {host: Str, port: Int}
type Ready = {listeners: List[Bound], urls: List[Str], hosts: List[Str], ports: List[Int]}
type LogLine = {round: Int, request: RequestRecord}
type SplitRounds = {first: List[RequestRecord], second: List[RequestRecord]}

pure fail(message: Str) -> CaseError {
  CaseError.Failed(message:)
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

pure int_of(value: Any) -> Int? {
  if value is Int {
    match value.require(Int) {
      Ok(found) => return found
      Err(_) => return null
    }
  }
  null
}

pure field(map: Map[Any], key: Str) -> Any {
  if key in map { map.get(key) ?? null } else { null }
}

pure text_field(map: Map[Any], key: Str) -> Str {
  text_of(field(map, key)) ?? ""
}

pure expand(text: Str, ready: Ready, dir: Path) -> Str {
  var out = text
  for i in range(ready.urls.len()) {
    out = out.replace("{{url" + f"{i}" + "}}", with: ready.urls[i])
    out = out.replace("{{host" + f"{i}" + "}}", with: ready.hosts[i])
    out = out.replace("{{port" + f"{i}" + "}}", with: f"{ready.ports[i]}")
  }
  if !ready.urls.is_empty() {
    out = out.replace("{{base}}", with: ready.urls[0])
  }
  out.replace("{{dir}}", with: dir.display())
}

pure string_list(value: Any) -> List[Str] {
  var out: List[Str] = []
  if let items = as_list(value) {
    for item in items {
      out = out + [text_of(item) ?? ""]
    }
  }
  out
}

pure parse_ready(text: Str) -> Result[Ready, Error] {
  let decoded = match json.decode(text) {
    Ok(value) => value
    Err(error) => { return Err(fail(f"invalid ready file: {error.message}")) }
  }
  let map = if let found = as_map(decoded) {
    found
  } else {
    return Err(fail("ready file is not an object"))
  }
  var listeners: List[Bound] = []
  if let items = as_list(field(map, "listeners")) {
    for item in items {
      if let entry = as_map(item) {
        listeners = listeners + [Bound(host: text_field(entry, "host"), port: int_of(field(entry, "port")) ?? 0)]
      }
    }
  }
  Ok(Ready(
    listeners:,
    urls: string_list(field(map, "urls")),
    hosts: [entry.host for entry in listeners],
    ports: [entry.port for entry in listeners],
  ))
}

pure parse_request_line(line: Str) -> Result[LogLine, Error] {
  let decoded = match json.decode(line) {
    Ok(value) => value
    Err(error) => { return Err(fail(f"invalid log line: {error.message}")) }
  }
  let map = if let found = as_map(decoded) {
    found
  } else {
    return Err(fail("log line is not an object"))
  }
  var headers: List[HeaderRecord] = []
  if let items = as_list(field(map, "headers")) {
    for item in items {
      if let entry = as_map(item) {
        headers = headers + [HeaderRecord(name: text_field(entry, "name"), value: text_field(entry, "value"))]
      }
    }
  }
  let record = RequestRecord(
    method: text_field(map, "method"),
    target: text_field(map, "target"),
    headers:,
    body: text_field(map, "body"),
  )
  Ok(LogLine(round: int_of(field(map, "round")) ?? 0, request: record))
}

pure parse_log(text: Str) -> Result[List[LogLine], Error] {
  var out: List[LogLine] = []
  for line in text.split("\n") {
    if line.trim() == "" {
      continue
    }
    out = out + [parse_request_line(line)?]
  }
  Ok(out)
}

pure is_noise_header(name: Str) -> Bool {
  let lower = name.lower()
  lower == "user-agent" or lower == "accept-encoding" or lower == "content-length" or lower == "transfer-encoding" or lower == "connection" or lower == "referer"
}

type NormRequest = {method: Str, target: Str, headers: List[Str], body: Str}

pure normalized_headers(headers: List[HeaderRecord]) -> List[Str] {
  var grouped: Map[Str, List[Str]] = {}
  for item in headers {
    if is_noise_header(item.name) {
      continue
    }
    let name = item.name.lower()
    let existing = if name in grouped { grouped.get(name) ?? [] } else { [] }
    grouped = grouped.set(name, existing + [item.value])
  }
  var lines: List[Str] = []
  for name in grouped.keys() {
    let values = grouped.get(name) ?? []
    let sorted_values = sorted_strings(values)
    lines = lines + [name + ": " + sorted_values.join("|")]
  }
  lines
}

pure sorted_strings(items: List[Str]) -> List[Str] {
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

pure normalize_request(request: RequestRecord) -> NormRequest {
  NormRequest(method: request.method, target: request.target, headers: normalized_headers(request.headers), body: request.body)
}

pure show_bytes(data: Bytes) -> Str {
  data.utf8() ?? data.dump()
}

## Compare two outcomes and report every differing field.
export pure diff_outcomes(go_out: Outcome, xsh_out: Outcome, stderr_mode: Str) -> List[Str] {
  var differences: List[Str] = []
  if go_out.exit != xsh_out.exit {
    differences = differences + [f"exit status: Go {go_out.exit}, XSH {xsh_out.exit}"]
  }
  if go_out.stdout != xsh_out.stdout {
    differences = differences + [f"stdout differs:\n--- Go ---\n{show_bytes(go_out.stdout)}\n--- XSH ---\n{show_bytes(xsh_out.stdout)}"]
  }
  if stderr_mode == "exact" and go_out.stderr != xsh_out.stderr {
    differences = differences + [f"stderr differs:\n--- Go ---\n{show_bytes(go_out.stderr)}\n--- XSH ---\n{show_bytes(xsh_out.stderr)}"]
  }
  if stderr_mode == "empty" {
    if go_out.stderr != b"" {
      differences = differences + [f"Go stderr should be empty, got: {show_bytes(go_out.stderr)}"]
    }
    if xsh_out.stderr != b"" {
      differences = differences + [f"XSH stderr should be empty, got: {show_bytes(xsh_out.stderr)}"]
    }
  }
  if stderr_mode == "nonempty" {
    if go_out.stderr == b"" {
      differences = differences + ["Go stderr should not be empty"]
    }
    if xsh_out.stderr == b"" {
      differences = differences + ["XSH stderr should not be empty"]
    }
  }
  if go_out.requests.len() != xsh_out.requests.len() {
    differences = differences + [f"request count: Go {go_out.requests.len()}, XSH {xsh_out.requests.len()}"]
  }
  let count = if go_out.requests.len() < xsh_out.requests.len() { go_out.requests.len() } else { xsh_out.requests.len() }
  for i in range(count) {
    let go_req = normalize_request(go_out.requests[i])
    let xsh_req = normalize_request(xsh_out.requests[i])
    if go_req.method != xsh_req.method {
      differences = differences + [f"request {i} method: Go {go_req.method}, XSH {xsh_req.method}"]
    }
    if go_req.target != xsh_req.target {
      differences = differences + [f"request {i} target: Go {go_req.target}, XSH {xsh_req.target}"]
    }
    if go_req.headers != xsh_req.headers {
      differences = differences + [f"request {i} headers differ:\n--- Go ---\n{go_req.headers.join("\n")}\n--- XSH ---\n{xsh_req.headers.join("\n")}"]
    }
    if go_req.body != xsh_req.body {
      differences = differences + [f"request {i} body differs:\n--- Go ---\n{go_req.body}\n--- XSH ---\n{xsh_req.body}"]
    }
  }
  differences
}

pure header_values(request: RequestRecord, name: Str) -> List[Str] {
  let wanted = name.lower()
  [item.value for item in request.headers if item.name.lower() == wanted]
}

pure check_expected(requests: List[RequestRecord], exchanges: List[Any], ready: Ready, dir: Path, label: Str) -> List[Str] {
  var differences: List[Str] = []
  if requests.len() != exchanges.len() {
    differences = differences + [f"{label}: {requests.len()} requests, expected {exchanges.len()}"]
  }
  let count = if requests.len() < exchanges.len() { requests.len() } else { exchanges.len() }
  for i in range(count) {
    let exchange = as_map(exchanges[i]) ?? {}
    let expect_value = field(exchange, "expect")
    if let expected = as_map(expect_value) {
      let request = requests[i]
      if "method" in expected {
        let wanted = expand(text_field(expected, "method"), ready, dir)
        if request.method != wanted {
          differences = differences + [f"{label}: request {i} method {request.method}, expected {wanted}"]
        }
      }
      if "target" in expected {
        let wanted = expand(text_field(expected, "target"), ready, dir)
        if request.target != wanted {
          differences = differences + [f"{label}: request {i} target {request.target}, expected {wanted}"]
        }
      }
      if "body" in expected {
        let wanted = expand(text_field(expected, "body"), ready, dir)
        if request.body != wanted {
          differences = differences + [f"{label}: request {i} body {request.body}, expected {wanted}"]
        }
      }
      if let expected_headers = as_map(field(expected, "headers")) {
        for name in expected_headers.keys() {
          let actual = header_values(request, name)
          let wanted_value = field(expected_headers, name)
          if wanted_value == null {
            if !actual.is_empty() {
              differences = differences + [f"{label}: request {i} header {name} should be absent, got {actual.join("|")}"]
            }
          } else {
            let wanted = expand(text_of(wanted_value) ?? "", ready, dir)
            if actual.len() != 1 or actual[0] != wanted {
              differences = differences + [f"{label}: request {i} header {name} is {actual.join("|")}, expected {wanted}"]
            }
          }
        }
      }
    }
  }
  differences
}

pure split_rounds(lines: List[LogLine]) -> SplitRounds {
  var first: List[RequestRecord] = []
  var second: List[RequestRecord] = []
  for line in lines {
    if line.round == 0 {
      first = first + [line.request]
    } else if line.round == 1 {
      second = second + [line.request]
    }
  }
  {first: first, second: second}
}

proc run_client(target: Path, argv: List[Str], cwd: Path, overrides: Map[Str, Bytes], stdin: Bytes, out_path: Path, err_path: Path) [fs, process, error] -> Result[Outcome, Error] {
  let plan = process.command_argv(
    target,
    [target.display()] + argv,
    cwd: cwd,
    env: overrides,
    stdin: stdin,
    stdout: out_path,
    stderr: err_path,
    timeout: 30s,
  )
  let status = match process.run(plan) {
    Ok(found) => found
    Err(error) => { return Err(fail(f"could not run {target}: {error.message}"), cause: error) }
  }
  let exit_code = match status.shell_code() {
    Ok(code) => code
    Err(_) => -1
  }
  let stdout = if out_path.exists()? { out_path.read_bytes()? } else { b"" }
  let stderr = if err_path.exists()? { err_path.read_bytes()? } else { b"" }
  Ok(Outcome(exit: exit_code, stdout:, stderr:, requests: []))
}

proc attach_requests(outcome: Outcome, requests: List[RequestRecord]) -> Outcome {
  Outcome(exit: outcome.exit, stdout: outcome.stdout, stderr: outcome.stderr, requests:)
}

## Run one case through both implementations and compare their results.
export proc run_case(dir: Path, spec: CaseSpec) [env, fs, io, net, process, time, error] -> Result[Unit, Error] {
  let project = fs.cwd()?
  let recordings = match json.decode((project / "tests/fixtures/exchanges.json").read_text()?) {
    Ok(value) => value
    Err(error) => { return Err(fail(f"invalid exchanges fixture: {error.message}"), cause: error) }
  }
  let recording_map = if let found = as_map(recordings) {
    found
  } else {
    return Err(fail("exchanges fixture is not an object"))
  }
  if spec.fixture not in recording_map {
    return Err(fail(f"unknown recording: {spec.fixture}"))
  }
  var fixture_map = if let found = as_map(recording_map.get(spec.fixture) ?? null) {
    found
  } else {
    return Err(fail(f"recording {spec.fixture} is not an object"))
  }
  fixture_map = fixture_map.set("rounds", 2)
  let spec_path = dir / "spec.json"
  let ready_path = dir / "ready.json"
  let log_path = dir / "requests.jsonl"
  let server_out = dir / "server.out"
  let server_err = dir / "server.err"
  spec_path.write(json.encode(fixture_map)?)?
  let server_plan = process.command_argv(
    "sh",
    ["sh", (project / "bootstrap/pinned").display(), "xsh", (project / "tests/support/fake_github.xsh").display(), spec_path.display(), ready_path.display(), log_path.display()],
    cwd: project,
    stdout: server_out,
    stderr: server_err,
    timeout: 30s,
  )
  let server = spawn server_plan ?
  defer server.cancel(signal: "TERM", kill_after: 1s)
  var waited = 0
  while waited < 500 {
    if ready_path.exists()? {
      break
    }
    time.sleep(time.millis(20))?
    waited += 1
  }
  if !ready_path.exists()? {
    let detail = if server_err.exists()? { server_err.read_text()? } else { "" }
    return Err(fail(f"fake server did not start: {detail.trim()}"))
  }
  let ready = parse_ready(ready_path.read_text()?)?
  let cfg_dir = dir / "config"
  let home_dir = dir / "home"
  let state_dir = dir / "state"
  let data_dir = dir / "data"
  let xdg_config = dir / "xdg-config"
  let tmp_dir = dir / "tmp"
  let work_dir = dir / "work"
  for folder in [cfg_dir, home_dir, state_dir, data_dir, xdg_config, tmp_dir, work_dir] {
    folder.mkdir(parents: true)?
  }
  let original_home = env.get("HOME") ?? ""
  let original_cache = env.get("XDG_CACHE_HOME") ?? original_home + "/.cache"
  let original_config = env.get("XDG_CONFIG_HOME") ?? original_home + "/.config"
  let inherited_path = env.get("PATH") ?? ""
  let clean_path = [part for part in inherited_path.split(":") if "/.pi/agent" not in part].join(":")
  let base_env: Map[Str, Str] = {
    HOME: home_dir.display(),
    PATH: clean_path,
    TZ: "UTC",
    XDG_CONFIG_HOME: original_config,
    XDG_STATE_HOME: state_dir.display(),
    XDG_DATA_HOME: data_dir.display(),
    XDG_CACHE_HOME: original_cache,
    TMPDIR: tmp_dir.display(),
    GH_CONFIG_DIR: cfg_dir.display(),
    SSL_CERT_FILE: (project / "tests/fixtures/tls/ca.pem").display(),
    GH_TOKEN: "",
    GITHUB_TOKEN: "",
    GH_ENTERPRISE_TOKEN: "",
    GITHUB_ENTERPRISE_TOKEN: "",
    GH_HOST: "",
    GH_REPO: "",
    GH_DEBUG: "",
    GH_PAGER: "",
    PAGER: "",
    CI: "",
    CODESPACES: "",
    GH_NO_UPDATE_NOTIFIER: "1",
    NO_COLOR: "1",
    CLICOLOR: "0",
    GIT_CONFIG_GLOBAL: "/dev/null",
    GIT_CONFIG_SYSTEM: "/dev/null",
    AI_AGENT: "",
    AGENT: "",
    CODEX_SANDBOX: "",
    CODEX_CI: "",
    CODEX_THREAD_ID: "",
    GEMINI_CLI: "",
    COPILOT_CLI: "",
    OPENCODE: "",
    ANTIGRAVITY_AGENT: "",
    AUGMENT_AGENT: "",
    REPL_ID: "",
    CLAUDE_CODE_IS_COWORK: "",
    CLAUDECODE: "",
    CLAUDE_CODE: "",
    CURSOR_TRACE_ID: "",
    CURSOR_AGENT: "",
    CURSOR_EXTENSION_HOST_ROLE: "",
    TERM_PROGRAM: "",
    GOOSE_PROVIDER: "",
    SYNC_XSH_ASSET: "",
  }
  var env_map: Map[Str, Bytes] = {}
  for key in base_env.keys() {
    env_map = env_map.set(key, bytes.from_text(base_env.get(key) ?? ""))
  }
  for key in spec.env.keys() {
    env_map = env_map.set(key, bytes.from_text(expand(spec.env.get(key) ?? "", ready, dir)))
  }
  let hosts_text = expand(spec.hosts, ready, dir)
  if hosts_text != "" {
    (cfg_dir / "hosts.yml").write(hosts_text)?
  }
  let config_text = expand(spec.config_yml, ready, dir)
  if config_text != "" {
    (cfg_dir / "config.yml").write(config_text)?
  }
  for name in spec.files.keys() {
    let target = Path(f"{dir.display()}/{name}")
    target.parent().mkdir(parents: true)?
    target.write(expand(spec.files.get(name) ?? "", ready, dir))?
  }
  let expanded_argv = [expand(arg, ready, dir) for arg in spec.argv]
  let go_bin = project.parent() / "bin/gh"
  let xsh_bin = project / "bin/gh"
  let go_base = match run_client(go_bin, expanded_argv, work_dir, env_map, spec.stdin, dir / "go.out", dir / "go.err") {
    Ok(found) => found
    Err(error) => { return Err(fail(f"{spec.label}: Go run failed: {error.message}"), cause: error) }
  }
  let xsh_base = match run_client(xsh_bin, expanded_argv, work_dir, env_map, spec.stdin, dir / "xsh.out", dir / "xsh.err") {
    Ok(found) => found
    Err(error) => { return Err(fail(f"{spec.label}: XSH run failed: {error.message}"), cause: error) }
  }
  let server_status = match wait server {
    Ok(status) => status
    Err(error) => { return Err(fail(f"{spec.label}: fake server wait failed: {error.message}"), cause: error) }
  }
  let server_detail = if server_err.exists()? { server_err.read_text()? } else { "" }
  if !server_status.ok {
    return Err(fail(f"{spec.label}: fake server exited {server_status.shell_code() ?? -1}: {server_detail.trim()}"))
  }
  let log_text = if log_path.exists()? { log_path.read_text()? } else { "" }
  let lines = parse_log(log_text)?
  let rounds = split_rounds(lines)
  let go_out = attach_requests(go_base, rounds.first)
  let xsh_out = attach_requests(xsh_base, rounds.second)
  let exchanges = if let found = as_list(field(fixture_map, "exchanges")) {
    found
  } else {
    let none: List[Any] = []
    none
  }
  var differences = diff_outcomes(go_out, xsh_out, spec.stderr_mode)
  differences = differences + check_expected(go_out.requests, exchanges, ready, dir, spec.label + " Go")
  differences = differences + check_expected(xsh_out.requests, exchanges, ready, dir, spec.label + " XSH")
  if let wanted_exit = spec.expect_exit {
    if go_out.exit != wanted_exit {
      differences = differences + [f"{spec.label}: Go exit {go_out.exit}, expected {wanted_exit}"]
    }
    if xsh_out.exit != wanted_exit {
      differences = differences + [f"{spec.label}: XSH exit {xsh_out.exit}, expected {wanted_exit}"]
    }
  }
  for needle in spec.stdout_contains {
    let wanted = expand(needle, ready, dir)
    let go_text = show_bytes(go_out.stdout)
    let xsh_text = show_bytes(xsh_out.stdout)
    if wanted not in go_text {
      differences = differences + [f"{spec.label}: Go stdout lacks {wanted}"]
    }
    if wanted not in xsh_text {
      differences = differences + [f"{spec.label}: XSH stdout lacks {wanted}"]
    }
  }
  for needle in spec.stderr_contains {
    let wanted = expand(needle, ready, dir)
    let go_text = show_bytes(go_out.stderr)
    let xsh_text = show_bytes(xsh_out.stderr)
    if wanted not in go_text {
      differences = differences + [f"{spec.label}: Go stderr lacks {wanted}"]
    }
    if wanted not in xsh_text {
      differences = differences + [f"{spec.label}: XSH stderr lacks {wanted}"]
    }
  }
  if !differences.is_empty() {
    return Err(fail(differences.join("\n")))
  }
  Ok(())
}
