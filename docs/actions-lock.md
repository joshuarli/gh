# Lock GitHub Actions dependencies

This fork includes [github/gh-actions-lock](https://github.com/github/gh-actions-lock) as a built-in command. Run it from a repository root to create or update `.github/workflows/actions.lock`. Review the lockfile and any workflow edits before committing them.

```sh
gh actions-lock --no-fix
gh actions-lock
gh actions-lock --verify-local
gh actions-lock --verify --fail-on-warning
gh actions-lock --no-fix --json=valid,findings .github/workflows/ci.yml
```

Pass one or more workflow paths to limit the scan. Only a full scan prunes entries for deleted workflows. Use `--no-narrow` to keep partial versions. Use `--relock` to resolve refs again and advance moving refs. Investigate unexpected changes before using `--accept-moved` to accept a new commit.

`--verify-local` checks coverage offline without credentials. Use `--verify` for an online check of the locked pins or `--no-fix` for a report without edits. Online runs save diagnostic JSON in the user cache under `gh-actions-lock/logs`. With `--json`, read the result on stdout and diagnostics on stderr. Exit 0 means no blocking findings remain, 1 means findings remain, and 2 means the command could not complete. `--fail-on-warning` makes warnings blocking in the three read-only modes.

Sign in with `gh auth login` for github.com or your *.ghe.com tenant. `GH_TOKEN` and then `GITHUB_TOKEN` take precedence over the saved login. For public dependencies on github.com from a tenant, the command uses `GH_ACTIONS_LOCK_GITHUB_COM_TOKEN`, then a saved github.com login, then anonymous access. It keeps the tenant credential separate. See `gh actions-lock --help` for host selection and [troubleshooting](../internal/actionslock/docs/troubleshooting.md) for findings.

## Update the built-in command

Run the following from a clean checkout with Git, tar, Go and `fastermod` on PATH. Replace the example tag with the release to import.

```sh
script/vendor-actions-lock v0.5.1
go mod tidy
go test ./internal/actionslock/... ./cmd/gh
bash script/licenses linux amd64
```

The script replaces `internal/actionslock` with the tag's source, Go tests, fixtures, troubleshooting guide, MIT license and provenance. It rewrites imports and the command package, applies [the integration patch](../script/actions-lock.patch) and records the tag as the command version. Keep local adaptations in the patch so they survive the next import. Check the resolved commit against the intended release and compare the tag's go.mod with the root go.mod before accepting dependency changes. Confirm that the license report lists both gh-actions-lock and its lockfile parser. Run the script again with the same tag and check that the tree is unchanged.
