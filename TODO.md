Prefix: GHCL
Next: 12

### GHCL-11 · P2 · Start the pure XSH gh with GH0: api and auth token/status

- **Area:** XSH port
- **Where:** docs/xsh-port.md; a new directory for the XSH implementation
- **Problem:** gh is a Go program with a large dependency graph (Cobra, GraphQL clients, terminal rendering, YAML, keyring, gojq), and the fleet runs it on every host. The Laputa self-hosting fleet OS campaign needs a gh that is part of the XSH stack, and gh api with auth token and auth status covers 45% of the fleet's 1,170 invocations.
- **Recommendation:** First settle how --jq is evaluated (the owned jaq as a library or subprocess, or an XSH evaluator of the subset the fleet uses), from the list of --jq expressions the fleet uses. Then implement api (REST, --paginate, -f/-F/--input, methods, --hostname, graphql) and auth token/status in XSH, sharing HTTP, OAuth and record-and-replay with iac. Test it differentially against the Go build on recorded exchanges, covering output, exit status, the HTTP 404 error text, pagination, host selection and token precedence.
- **Fix with:** architect
- **Effort:** L

### GHCL-5 · P3 · Read remote details with fewer Git processes

- **Area:** Performance
- **Where:** `git/client.go:157-185`
- **Problem:** `Remotes` runs `git remote -v` and then a separate `git config --get-regexp` to read resolved remote values. Repository-aware commands pay for both processes during remote discovery. Both commands are still issued in `Remotes`.
- **Recommendation:** Consolidate remote URL and resolved-value reads into fewer Git invocations while preserving URL rewrites, fetch and push URLs, and empty-config behavior.
- **Fix with:** make-it-fast
- **Effort:** M

### GHCL-10 · P3 · Terminal version output omits the owned maintainer footer

- **Area:** Owned-tool CLI
- **Where:** `pkg/cmd/version/version.go:13-25`; `pkg/cmd/root/help.go:92-123`; `cmd/gh/footer_test.go:50-65`; `24a63c3ef`
- **Problem:** The `--version` route returns the version text before root help adds the maintainer footer, and the `version` command writes only the version text. The footer test expects the unchanged version output and checks that neither route contains the maintainer line under capture. Terminal version output remains a support discovery path.
- **Recommendation:** Implement both `--version` and the `version` subcommand. Show the same maintainer footer once in both terminal responses. Preserve the existing redirected and structured version formats. Keep `-v` as an alias only where it already means version, and preserve verbose or other meanings elsewhere. Test both required forms on a PTY and under capture.
- **Fix with:** none
- **Effort:** S

