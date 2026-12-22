Prefix: GHCL
Next: 12

### GHCL-11 · P2 · Finish the pure XSH gh credential and sharing edge after GH0

- **Area:** XSH port
- **Where:** `xsh/`; docs/xsh-port.md
- **Problem:** GH0 is implemented in `xsh/` with offline differential tests against the Go build: `gh api` (REST methods, `-f`/`-F`/`--input`, `--paginate`, `--slurp`, `--jq` through the owned jaq subprocess, `-H`, `-i`, `--hostname`, `--silent`, placeholders, GraphQL) and `gh auth token`/`auth status` with the Go fork's host selection and token precedence. What remains from the original request is credential lifecycle and cross-repository sharing: keyring/secure storage, refreshable or expiring credentials and automatic refresh, and factoring the HTTP/client/record-and-replay modules shared with iac's Google engine into a typed GitHub SDK that Niceforge can use. GH0 also leaves `--template`, `--cache`, `--verbose`, `--preview`, `--allow-escape-sequences`, `auth status --json`, OAuth scope/SSO hints, and terminal rendering out of scope.
- **Recommendation:** Port the remaining credential storage and refresh path (or retire it explicitly), then share `xsh/lib/http.xsh` and the record-and-replay harness with iac through the typed GitHub SDK if the campaign still needs Niceforge reuse. Add only the remaining unsupported flags the fleet audit finds in use.
- **Fix with:** architect
- **Effort:** M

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

