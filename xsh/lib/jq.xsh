##! Query evaluation through the fleet's owned jaq program.

## A query error from jaq.
export error JqError = Failed(message: Str)

## Evaluate expression against body, formatting top-level scalars as gh does.
export proc apply(expression: Str, body: Bytes) [process, error] -> Result[Bytes, Error] {
  let attempt = try run.capture --bytes --timeout=30s jaq -S -c $expression < (body)
  let captured = match attempt {
    Ok(found) => found
    Err(failure) => { return Err(JqError.Failed(message: f"jaq: {failure.message}")) }
  }
  if !captured.status.ok {
    let detail = captured.stderr.utf8() ?? ""
    let trimmed = detail.trim()
    let message = if trimmed == "" { f"jaq exited {captured.status.shell_code() ?? 1}" } else { trimmed }
    return Err(JqError.Failed(message:))
  }
  let text = match captured.stdout.utf8() {
    Ok(found) => found
    Err(_) => { return Err(JqError.Failed(message: "jaq produced invalid UTF-8")) }
  }
  if text == "" {
    return Ok(b"")
  }
  let lines = text.split("\n")
  var out = ""
  for index, line in lines {
    if index == lines.len() - 1 and line == "" {
      continue
    }
    if line == "null" {
      out += "\n"
    } else if line.starts_with("\"") {
      let decoded = json.decode(line)?
      let value = decoded.require(Str)?
      out += value + "\n"
    } else {
      out += line + "\n"
    }
  }
  Ok(bytes.from_text(out))
}
