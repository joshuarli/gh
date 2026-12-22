use harness

const HOSTS_GITHUB = "github.com:\n  users:\n    monalisa:\n      oauth_token: gho_hosttoken\n    monalisa2:\n      oauth_token: gho_user2token\n  git_protocol: https\n  user: monalisa\n  oauth_token: gho_hosttoken\n"

const HOSTS_MULTI = "github.com:\n  users:\n    monalisa:\n      oauth_token: gho_hosttoken\n  git_protocol: https\n  user: monalisa\n  oauth_token: gho_hosttoken\nghe.example.com:\n  users:\n    ghemona:\n      oauth_token: gho_ghehosttoken\n  git_protocol: https\n  user: ghemona\n  oauth_token: gho_ghehosttoken\n"

type TokenCase = {label: Str, argv: List[Str], hosts: Str, env: Map[Str, Str], token: Str}

test auth_token_precedence_matches_the_go_oracle { |ctx|
  let cases: List[TokenCase] = [
    TokenCase(label: "hosts", argv: ["auth", "token"], hosts: HOSTS_GITHUB, env: {}, token: "gho_hosttoken"),
    TokenCase(label: "gh_token", argv: ["auth", "token"], hosts: HOSTS_GITHUB, env: {GH_TOKEN: "gho_ghtoken", GITHUB_TOKEN: "gho_githubb"}, token: "gho_ghtoken"),
    TokenCase(label: "github_token", argv: ["auth", "token"], hosts: HOSTS_GITHUB, env: {GH_TOKEN: "", GITHUB_TOKEN: "gho_githubb"}, token: "gho_githubb"),
    TokenCase(label: "gh_enterprise_token", argv: ["auth", "token", "--hostname", "ghe.example.com"], hosts: HOSTS_MULTI, env: {GH_ENTERPRISE_TOKEN: "gho_gheent", GITHUB_ENTERPRISE_TOKEN: "gho_gheent2"}, token: "gho_gheent"),
    TokenCase(label: "github_enterprise_token", argv: ["auth", "token", "--hostname", "ghe.example.com"], hosts: HOSTS_MULTI, env: {GITHUB_ENTERPRISE_TOKEN: "gho_gheent2"}, token: "gho_gheent2"),
    TokenCase(label: "enterprise_hosts", argv: ["auth", "token", "--hostname", "ghe.example.com"], hosts: HOSTS_MULTI, env: {}, token: "gho_ghehosttoken"),
    TokenCase(label: "gh_token_not_for_enterprise", argv: ["auth", "token", "--hostname", "ghe.example.com"], hosts: HOSTS_MULTI, env: {GH_TOKEN: "gho_ghtoken"}, token: "gho_ghehosttoken"),
    TokenCase(label: "gh_host_selection", argv: ["auth", "token"], hosts: HOSTS_MULTI, env: {GH_HOST: "ghe.example.com"}, token: "gho_ghehosttoken"),
    TokenCase(label: "token_for_user", argv: ["auth", "token", "--user", "monalisa2"], hosts: HOSTS_GITHUB, env: {GH_TOKEN: "gho_ghtoken"}, token: "gho_user2token"),
  ]
  for entry in cases {
    let dir = test.temp_dir(ctx)?
    harness.run_case(dir, harness.CaseSpec(
      fixture: "no_requests",
      argv: entry.argv,
      env: entry.env,
      hosts: entry.hosts,
      stderr_mode: "empty",
      stdout_contains: [entry.token],
      label: entry.label,
    ))?
  }
  let missing_dir = test.temp_dir(ctx)?
  harness.run_case(missing_dir, harness.CaseSpec(
    fixture: "no_requests",
    argv: ["auth", "token"],
    stderr_mode: "exact",
    expect_exit: 1,
    stderr_contains: ["no oauth token found for github.com"],
    label: "missing_token",
  ))?
}

test auth_status_with_hosts_token_matches { |ctx|
  let hosts = "127.0.0.1:{{port0}}:\n  git_protocol: https\n  user: monalisa\n  oauth_token: gho_hoststoken\n127.0.0.1:\n  oauth_token: gho_hoststoken\n"
  let dir = test.temp_dir(ctx)?
  harness.run_case(dir, harness.CaseSpec(
    fixture: "auth_status_hosts",
    argv: ["auth", "status", "--hostname", "127.0.0.1:{{port0}}"],
    hosts:,
    stderr_mode: "empty",
    stdout_contains: ["Logged in to 127.0.0.1:{{port0}} account monalisa", "Token scopes: 'repo', 'read:org'"],
    label: "status_hosts",
  ))?
  let shown_dir = test.temp_dir(ctx)?
  harness.run_case(shown_dir, harness.CaseSpec(
    fixture: "auth_status_hosts",
    argv: ["auth", "status", "--hostname", "127.0.0.1:{{port0}}", "--show-token"],
    hosts:,
    stderr_mode: "empty",
    stdout_contains: ["Token: gho_hoststoken"],
    label: "status_show_token",
  ))?
}

test auth_status_without_token_and_env_token_match { |ctx|
  let none_dir = test.temp_dir(ctx)?
  harness.run_case(none_dir, harness.CaseSpec(
    fixture: "no_requests",
    argv: ["auth", "status"],
    stderr_mode: "exact",
    expect_exit: 1,
    stderr_contains: ["You are not logged into any GitHub hosts. To log in, run: gh auth login"],
    label: "status_no_token",
  ))?
  let env_dir = test.temp_dir(ctx)?
  harness.run_case(env_dir, harness.CaseSpec(
    fixture: "auth_status_env",
    argv: ["auth", "status"],
    env: {GH_HOST: "127.0.0.1:{{port0}}", GH_ENTERPRISE_TOKEN: "gho_envtoken"},
    stderr_mode: "empty",
    stdout_contains: ["Logged in to 127.0.0.1:{{port0}} account monalisa (GH_ENTERPRISE_TOKEN)", "Token scopes: 'repo', 'read:org'"],
    label: "status_env_token",
  ))?
  let missing_dir = test.temp_dir(ctx)?
  let hosts = "example.test:\n  api_host: 127.0.0.1:{{port0}}\n  oauth_token: gho_hoststoken\n"
  harness.run_case(missing_dir, harness.CaseSpec(
    fixture: "no_requests",
    argv: ["auth", "status", "--hostname", "missing.test"],
    hosts:,
    stderr_mode: "exact",
    expect_exit: 1,
    stderr_contains: ["You are not logged into any accounts on missing.test"],
    label: "status_missing_host",
  ))?
}
