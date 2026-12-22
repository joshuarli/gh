use harness

pure enterprise_env() -> Map[Str, Str] {
  {GH_HOST: "127.0.0.1:{{port0}}", GH_ENTERPRISE_TOKEN: "fake-enterprise-token"}
}

test rest_methods_match_the_go_oracle { |ctx|
  let cases = [
    {fixture: "get_repo", argv: ["api", "repos/octo-org/octo-repo"]},
    {fixture: "post_issue", argv: ["api", "repos/octo-org/octo-repo/issues", "-f", "title=hello", "-f", "body=world"]},
    {fixture: "patch_issue", argv: ["api", "repos/octo-org/octo-repo/issues/123", "-X", "PATCH", "-f", "title=renamed"]},
    {fixture: "put_file", argv: ["api", "repos/octo-org/octo-repo/contents/README.md", "-X", "PUT", "-F", "message=update readme", "-F", "content=aGVsbG8="]},
    {fixture: "delete_issue", argv: ["api", "repos/octo-org/octo-repo/issues/123", "-X", "DELETE"]},
  ]
  for entry in cases {
    let dir = test.temp_dir(ctx)?
    harness.run_case(dir, harness.CaseSpec(fixture: entry.fixture, argv: entry.argv, env: enterprise_env(), stderr_mode: "empty", label: entry.fixture))?
  }
}

test magic_fields_nested_arrays_and_inputs_match { |ctx|
  let fields_dir = test.temp_dir(ctx)?
  harness.run_case(fields_dir, harness.CaseSpec(
    fixture: "fields_magic",
    argv: [
      "api", "repos/octo-org/octo-repo/issues",
      "-f", "raw=string",
      "-F", "bool_true=true",
      "-F", "bool_false=false",
      "-F", "nothing=null",
      "-F", "number=42",
      "-F", "files[myfile.txt][content]=@{{dir}}/value.txt",
      "-F", "nested[inner]=deep",
      "-F", "deep[a][b]=c",
      "-F", "tags[]=one",
      "-F", "tags[]=two",
      "-F", "items[][name]=alpha",
      "-F", "items[][count]=1",
      "-F", "items[][name]=beta",
      "-F", "items[][count]=2",
      "-F", "empty[]",
    ],
    env: enterprise_env(),
    files: {"value.txt": "from file"},
    stderr_mode: "empty",
    label: "fields_magic",
  ))?
  let file_dir = test.temp_dir(ctx)?
  harness.run_case(file_dir, harness.CaseSpec(
    fixture: "input_file",
    argv: ["api", "repos/octo-org/octo-repo/issues", "--input", "{{dir}}/input.json", "-f", "extra=yes"],
    env: enterprise_env(),
    files: {"input.json": "{\"title\":\"from file\",\"n\":1}"},
    stderr_mode: "empty",
    label: "input_file",
  ))?
  let stdin_dir = test.temp_dir(ctx)?
  harness.run_case(stdin_dir, harness.CaseSpec(
    fixture: "input_stdin",
    argv: ["api", "repos/octo-org/octo-repo/issues", "--input", "-"],
    env: enterprise_env(),
    stdin: bytes.from_text("{\"title\":\"from stdin\"}"),
    stderr_mode: "empty",
    label: "input_stdin",
  ))?
}

test pagination_and_slurp_match { |ctx|
  let dir = test.temp_dir(ctx)?
  harness.run_case(dir, harness.CaseSpec(
    fixture: "paginate",
    argv: ["api", "repos/octo-org/octo-repo/issues", "--paginate"],
    env: enterprise_env(),
    stderr_mode: "empty",
    label: "paginate",
  ))?
  let slurp_dir = test.temp_dir(ctx)?
  harness.run_case(slurp_dir, harness.CaseSpec(
    fixture: "paginate",
    argv: ["api", "repos/octo-org/octo-repo/issues", "--paginate", "--slurp"],
    env: enterprise_env(),
    stderr_mode: "empty",
    label: "paginate_slurp",
  ))?
}

test graphql_variables_and_pagination_match { |ctx|
  let vars_dir = test.temp_dir(ctx)?
  harness.run_case(vars_dir, harness.CaseSpec(
    fixture: "graphql_variables",
    argv: [
      "api", "graphql",
      "-f", "query=query($owner: String!, $name: String!){repository(owner:$owner,name:$name){name}}",
      "-F", "owner=octo-org",
      "-F", "name=octo-repo",
    ],
    env: enterprise_env(),
    stderr_mode: "empty",
    label: "graphql_variables",
  ))?
  let page_dir = test.temp_dir(ctx)?
  harness.run_case(page_dir, harness.CaseSpec(
    fixture: "graphql_paginate",
    argv: [
      "api", "graphql", "--paginate",
      "-f", "query=query($endCursor: String){viewer{repositories(first:100,after:$endCursor){nodes{name} pageInfo{hasNextPage endCursor}}}}",
      "-F", "owner=octo-org",
    ],
    env: enterprise_env(),
    stderr_mode: "empty",
    label: "graphql_paginate",
  ))?
}

test jq_headers_include_and_silent_match { |ctx|
  let jq_dir = test.temp_dir(ctx)?
  harness.run_case(jq_dir, harness.CaseSpec(
    fixture: "jq",
    argv: ["api", "repos/octo-org/octo-repo/contributors", "--jq", ".[].name"],
    env: enterprise_env(),
    stderr_mode: "empty",
    label: "jq",
  ))?
  let headers_dir = test.temp_dir(ctx)?
  harness.run_case(headers_dir, harness.CaseSpec(
    fixture: "headers",
    argv: ["api", "repos/octo-org/octo-repo/readme", "-H", "Accept: application/vnd.github.raw+json", "-H", "X-Test: value"],
    env: enterprise_env(),
    stderr_mode: "empty",
    label: "headers",
  ))?
  let include_dir = test.temp_dir(ctx)?
  harness.run_case(include_dir, harness.CaseSpec(
    fixture: "include",
    argv: ["api", "repos/octo-org/octo-repo", "-i"],
    env: enterprise_env(),
    stderr_mode: "empty",
    label: "include",
  ))?
  let silent_dir = test.temp_dir(ctx)?
  harness.run_case(silent_dir, harness.CaseSpec(
    fixture: "silent",
    argv: ["api", "repos/octo-org/octo-repo", "--silent"],
    env: enterprise_env(),
    stderr_mode: "empty",
    label: "silent",
  ))?
}

test host_selection_api_host_and_placeholders_match { |ctx|
  let host_dir = test.temp_dir(ctx)?
  let hosts = "example.test:\n  api_host: 127.0.0.1:{{port0}}\n  oauth_token: fake-example\nother.test:\n  api_host: 127.0.0.1:1\n  oauth_token: fake-other\n"
  harness.run_case(host_dir, harness.CaseSpec(
    fixture: "hostname_api_host",
    argv: ["api", "--hostname", "example.test", "user"],
    env: {GH_ENTERPRISE_TOKEN: "fake-enterprise-token"},
    hosts:,
    stderr_mode: "empty",
    label: "hostname",
  ))?
  let default_dir = test.temp_dir(ctx)?
  let single = "example.test:\n  api_host: 127.0.0.1:{{port0}}\n  oauth_token: fake-example\n"
  harness.run_case(default_dir, harness.CaseSpec(
    fixture: "hostname_api_host",
    argv: ["api", "user"],
    env: {GH_ENTERPRISE_TOKEN: "fake-enterprise-token"},
    hosts: single,
    stderr_mode: "empty",
    label: "default_host",
  ))?
  let placeholder_dir = test.temp_dir(ctx)?
  harness.run_case(placeholder_dir, harness.CaseSpec(
    fixture: "placeholders",
    argv: ["api", "repos/{owner}/{repo}/issues", "-F", "title={owner}-{repo}"],
    env: enterprise_env().set("GH_REPO", "octo-org/octo-repo"),
    stderr_mode: "empty",
    label: "placeholders",
  ))?
}

test errors_redirect_and_dropped_connection_match { |ctx|
  let not_found_json_dir = test.temp_dir(ctx)?
  harness.run_case(not_found_json_dir, harness.CaseSpec(
    fixture: "not_found_json",
    argv: ["api", "repos/octo-org/missing"],
    env: enterprise_env(),
    stderr_mode: "exact",
    expect_exit: 1,
    stderr_contains: ["HTTP 404", "Not Found"],
    label: "not_found_json",
  ))?
  let not_found_text_dir = test.temp_dir(ctx)?
  harness.run_case(not_found_text_dir, harness.CaseSpec(
    fixture: "not_found_text",
    argv: ["api", "repos/octo-org/missing-text"],
    env: enterprise_env(),
    stderr_mode: "exact",
    expect_exit: 1,
    stdout_contains: ["Not Found"],
    stderr_contains: ["HTTP 404"],
    label: "not_found_text",
  ))?
  let malformed_dir = test.temp_dir(ctx)?
  harness.run_case(malformed_dir, harness.CaseSpec(
    fixture: "malformed_json",
    argv: ["api", "repos/octo-org/broken"],
    env: enterprise_env(),
    stderr_mode: "nonempty",
    expect_exit: 1,
    label: "malformed_json",
  ))?
  let dropped_dir = test.temp_dir(ctx)?
  harness.run_case(dropped_dir, harness.CaseSpec(
    fixture: "dropped",
    argv: ["api", "repos/octo-org/dropped"],
    env: enterprise_env(),
    stderr_mode: "nonempty",
    expect_exit: 1,
    label: "dropped",
  ))?
  let redirect_dir = test.temp_dir(ctx)?
  harness.run_case(redirect_dir, harness.CaseSpec(
    fixture: "redirect_cross_host",
    argv: ["api", "repos/octo-org/octo-repo/redirect"],
    env: enterprise_env(),
    stderr_mode: "empty",
    label: "redirect_cross_host",
  ))?
}

test comparator_fails_when_one_compared_field_changes {
  let headers = [harness.HeaderRecord(name: "Authorization", value: "token fake")]
  let request = harness.RequestRecord(method: "GET", target: "/api/v3/x", headers:, body: "")
  let base = harness.Outcome(exit: 0, stdout: bytes.from_text("ok\n"), stderr: b"", requests: [request])
  assert harness.diff_outcomes(base, base, "exact").is_empty()
  let changed_exit = harness.Outcome(exit: 1, stdout: base.stdout, stderr: base.stderr, requests: base.requests)
  assert !harness.diff_outcomes(base, changed_exit, "exact").is_empty()
  let changed_stdout = harness.Outcome(exit: base.exit, stdout: bytes.from_text("bad\n"), stderr: base.stderr, requests: base.requests)
  assert !harness.diff_outcomes(base, changed_stdout, "exact").is_empty()
  let changed_method_request = harness.RequestRecord(method: "POST", target: request.target, headers: request.headers, body: request.body)
  let changed_method = harness.Outcome(exit: base.exit, stdout: base.stdout, stderr: base.stderr, requests: [changed_method_request])
  assert !harness.diff_outcomes(base, changed_method, "exact").is_empty()
  let changed_target_request = harness.RequestRecord(method: request.method, target: "/api/v3/y", headers: request.headers, body: request.body)
  let changed_target = harness.Outcome(exit: base.exit, stdout: base.stdout, stderr: base.stderr, requests: [changed_target_request])
  assert !harness.diff_outcomes(base, changed_target, "exact").is_empty()
  let changed_header_request = harness.RequestRecord(method: request.method, target: request.target, headers: [harness.HeaderRecord(name: "Authorization", value: "token other")], body: request.body)
  let changed_header = harness.Outcome(exit: base.exit, stdout: base.stdout, stderr: base.stderr, requests: [changed_header_request])
  assert !harness.diff_outcomes(base, changed_header, "exact").is_empty()
  let changed_body_request = harness.RequestRecord(method: request.method, target: request.target, headers: request.headers, body: "{}")
  let changed_body = harness.Outcome(exit: base.exit, stdout: base.stdout, stderr: base.stderr, requests: [changed_body_request])
  assert !harness.diff_outcomes(base, changed_body, "exact").is_empty()
  let changed_stderr = harness.Outcome(exit: base.exit, stdout: base.stdout, stderr: bytes.from_text("error\n"), requests: base.requests)
  assert !harness.diff_outcomes(base, changed_stderr, "exact").is_empty()
}
