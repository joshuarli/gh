type Captured = {ok: Bool, stdout: Str, stderr: Str}

proc invoke(argv: List[Str]) [process, error] -> Result[Captured, Error] {
  let captured = try run.capture --bytes --timeout=10s sh bin/gh @argv
  match captured {
    Ok(found) => Ok(Captured(
      ok: found.status.ok,
      stdout: found.stdout.utf8() ?? "",
      stderr: found.stderr.utf8() ?? "",
    ))
    Err(error) => Err(error)
  }
}

test unsupported_commands_and_flags_fail_without_acting { |ctx|
  test.timeout(ctx, 60s)
  for case in [
    {argv: ["release", "list"], says: "unknown command"},
    {argv: ["issue", "list"], says: "unknown command"},
    {argv: ["auth", "login"], says: "unknown command"},
    {argv: ["auth", "token", "--secure-storage"], says: "--secure-storage"},
    {argv: ["auth", "status", "--json", "hosts"], says: "unknown flag"},
    {argv: ["api", "--template", "{{.name}}", "repos/o/r"], says: "unknown flag"},
    {argv: ["api", "repos/o/r", "--verbose"], says: "unknown flag"},
    {argv: ["api", "repos/o/r", "--not-a-flag"], says: "unknown flag"},
    {argv: ["api", "repos/o/r", "--hostname", "bad:host"], says: "invalid hostname"},
    {argv: ["api", "repos/o/r", "--slurp"], says: "`--paginate` required"},
    {argv: ["api", "repos/o/r", "-X", "POST", "--paginate"], says: "not supported for non-GET"},
  ] {
    let ran = invoke(case.argv)?
    assert !ran.ok, f"{case.argv.join(" ")} unexpectedly succeeded"
    assert ran.stdout == "", f"{case.argv.join(" ")} wrote stdout: {ran.stdout}"
    assert case.says in ran.stderr, f"{case.argv.join(" ")} stderr: {ran.stderr}"
  }
}
