##! HTTP transport for the pure XSH gh.

## One HTTP header name and value.
export type Header = {name: Str, value: Str}

## One complete HTTP response after redirects.
export type Response = {
  status: Int,
  reason: Str,
  headers: List[Header],
  body: Bytes,
  url: Str,
  effective_url: Str,
  redirect_count: Int,
}

## How many redirects a request follows, as Go's http.Client does by default.
export const MAX_REDIRECTS = 10
## Largest response body the transport accepts.
export const BODY_LIMIT = 33554432
## Wall-clock limit for one request and its redirects.
export const REQUEST_TIMEOUT = 300s

pure wire_headers(headers: List[Header]) -> List[Header] {
  [Header(name: item.name, value: item.value) for item in headers]
}

## Send one HTTP request, following redirects and dropping credentials when the origin changes.
export proc send(method: Str, url: Str, headers: List[Header], body: Bytes?, timeout: Duration) [net, time, error] -> Result[Response, Error] {
  let wire = wire_headers(headers)
  let outcome = if body == null {
    net.request({
      method: method,
      url: url,
      headers: wire,
      timeout: timeout,
      redirects: MAX_REDIRECTS,
      max_body_bytes: BODY_LIMIT,
    })
  } else {
    net.request({
      method: method,
      url: url,
      headers: wire,
      body: body ?? b"",
      timeout: timeout,
      redirects: MAX_REDIRECTS,
      max_body_bytes: BODY_LIMIT,
    })
  }
  let reply = outcome?
  let received = [Header(name: item.name, value: item.value) for item in reply.headers if item.name.lower() != "connection"]
  Ok(Response(
    status: reply.status,
    reason: reply.reason,
    headers: received,
    body: reply.body,
    url: reply.url,
    effective_url: reply.effective_url,
    redirect_count: reply.redirect_count,
  ))
}
