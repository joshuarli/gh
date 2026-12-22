# A pure XSH gh

The Go fork in this repository stays the reference: it is what the fleet runs, and it is the differential oracle for an XSH implementation of the same commands. That implementation is part of the [Laputa self-hosting fleet OS](https://github.com/laputa-systems/stuff/blob/main/docs/roadmap.md#campaign-laputa-self-hosting-fleet-os-approved-2026-12-21-tier-1) campaign. It lives here, in its own directory, so rebases on `cli/cli` do not touch it. The Go build stays until the port qualifies.

## What the fleet uses

An audit on 2026-12-21 counted 1,170 invocations in 71 repositories: 864 in scripts, tools and CI, 210 in tests, and 96 in agent instructions and skills. It searched `~/repos`, `~/repos/laputa-systems`, `~/usr` and `~/.agents`, and left out vendored code, fixtures and generated `actions.lock` headers. The counts are pattern matches, so treat them as roughly ±5%.

| Command | Uses | Repositories | Flags that matter |
| --- | --- | --- | --- |
| `api` | 528 | 58 | `--jq` 236, `-f` 63, `--paginate` 59, `--method`/`-X` 28, `--hostname` 11, `-H`, `--input`, `--slurp`, `-F` |
| `release create` | 141 | 62 | `--prerelease`, `--repo`, `--verify-tag`, `--title`, `--notes-file`, `--target` |
| `release list` | 60 | 48 | `--limit`, `--repo`, `--exclude-drafts` |
| `run list` | 48 | 42 | `--repo`, `--commit`, `--limit`, `--json` |
| `pr view` | 40 | 8 | `--json`, `--jq`, `--repo`, `--comments` |
| `pr checks` | 39 | 6 | `--watch` (for its exit status), `--json`, `--required` |
| `release download` | 28 | 19 | `--repo`, `--dir`, `--pattern`, `--clobber` |
| `pr list` | 22 | 7 | `--head`, `--state`, `--json` |
| `release upload` | 22 | 15 | `--clobber`, `--repo` |
| `workflow run` | 19 | 8 | `-f`, `--ref` |
| `release view` | 17 | 13 | `--json`, `--jq` |
| `auth token` | 15 | 4 | `--hostname` |
| `pr create` | 15 | 8 | `--title`, `--body`, `--body-file`, `--draft`, `--head`, `--base`, `--fill` |
| `actions-lock` | 14 | 1 | `--verify`, `--verify-local`, `--fail-on-warning`; its lock files are in 91 repositories |
| `auth login`, `auth status`, `auth setup-git`, `auth git-credential` | 29 | 13 | |
| `run view`, `run download`, `run watch`, `run cancel`, `run rerun` | 26 | 9 | |
| `pr merge`, `pr edit`, `pr comment`, `pr close` | 27 | 7 | `--merge`, `--squash`, `--match-head-commit` |
| `issue`, `label`, `repo view` and the rest | about 60 | | |

`gh api` reaches 73 distinct endpoints. The three biggest are `repos/{owner}/{repo}` (127), `git/ref/tags/{tag}` (81) and `git/refs` (51), and about 120 calls build their path at run time. GraphQL appears 16 times, mostly in Niceforge's `scripts/forge-fleet-preserve.xsh` with `--paginate --slurp`. There are 14 writes, using POST, PATCH, PUT and DELETE.

Some callers depend on output text, which the port must keep:

- `HTTP 404` and `Not Found` in the error text of `gh api`. Release workflows in ctrs and stuff test for it, as do `bt/dev/interop/run.py` and `github-actions-report`.
- The raw token that `auth token` prints.
- The exit status of `pr checks --watch`.

No caller parses the tables of `pr` or `run`.

## Order

1. **GH0:** `api`, covering REST, `--paginate`, `-f`/`-F`/`--input`, methods, `--hostname` and GraphQL, plus `auth token` and `auth status` with the Go fork's token precedence and host selection. This covers 45% of all uses.
2. **GH1:** the `release` commands and `repo view`. The fleet's release workflows depend on them.
3. **GH2:** `run`, `workflow run`, and `pr view`, `checks`, `list`, `create` and `merge`.
4. **GH3:** `actions-lock`, which fleet policy depends on.
5. **GH4:** the rest of what this fork keeps.

Each step is differential-tested against the Go fork on recorded HTTP exchanges, replayed offline. That covers flags, `--json` output, exit statuses, error text, pagination, host selection and credential precedence. GH0 keeps the HTTP and record-and-replay modules in `xsh/`; sharing them with iac's Google engine through the typed GitHub SDK that Niceforge can use remains future work.

## Settled decision: `--jq`

`--jq` runs the fleet's owned `jaq` as a pinned subprocess (the fleet pins 3.2.0), never a second jq engine and never an XSH subset evaluator. The owner approved this after the usage audit: `gh api --jq` alone appears in 236 calls, and the owned jaq is already the fleet's structured-data tool, so there is no second engine to maintain and no growing subset of jq syntax to reimplement. `xsh/lib/jq.xsh` runs `jaq -S -c` and formats its output the way gh prints top-level scalars.

## GH0

GH0 lives in `xsh/` beside the Go tree. The HTTP transport (`xsh/lib/http.xsh`), GitHub client (`xsh/lib/github.xsh`), and command-line parser (`xsh/lib/cli_args.xsh`) are separate modules so later slices reuse them without a framework. `xsh/lib/api_cmd.xsh`, `xsh/lib/auth_cmd.xsh`, `xsh/lib/jq.xsh` and `xsh/lib/repo.xsh` hold the commands.

It covers:

- `gh api`: REST for every method (`-X`/`--method`, including GET, POST, PATCH, PUT and DELETE), `-f`/`--raw-field`, `-F`/`--field` (typed values, `@file`, `@-`, nested and array keys), `--input FILE` and `--input -`, `-H`/`--header`, `-i`/`--include`, `--paginate`, `--slurp`, `--jq`, `--hostname`, `--silent`, `{owner}`/`{repo}`/`{branch}` placeholders (and colon forms), GraphQL with variables and cursor pagination, and `api_host`.
- `gh auth token`: host selection (`--hostname`, `GH_HOST`, single-host default) and token precedence (`GH_TOKEN`, `GITHUB_TOKEN`, `GH_ENTERPRISE_TOKEN`, `GITHUB_ENTERPRISE_TOKEN`, `hosts.yml`), plus `--user` from `hosts.yml`.
- `gh auth status`: the same host selection and token precedence, `--hostname`, `--active`, `--show-token`, `--no-refresh`, the scope check, masked tokens by default, and the GraphQL login lookup for environment tokens.
- Offline differential tests (`make xsh-test`) replay recorded HTTP exchanges from a local fake HTTPS server through both the Go build and `xsh/bin/gh`, comparing stdout bytes, exit status, request method, target, significant headers and body. They cover the list above, `HTTP 404`/`Not Found`, malformed JSON, a dropped connection, and a cross-host redirect that must not forward `Authorization`. `xsh/bootstrap/xsh.lock` and `xsh/bootstrap/xsht.lock` pin the XSH runtime and test runner, and the CI `xsh-test` job pins jaq 3.2.0.

It does not cover, in GH0:

- Keyring or secure storage (`--secure-storage` is rejected) and refreshable or expiring credentials or automatic token refresh. Environment tokens and `hosts.yml` are the credential sources.
- Full command help: only a short usage line is printed; the Go command help text and examples are not ported.
- `--template`, `--cache`, `--verbose`, `--preview`, `--allow-escape-sequences`, or `auth status --json`; unsupported flags and commands fail with a message and nonzero status before acting.
- Terminal rendering: no pager, JSON coloring, or terminal escape and binary guards. Output is the plain pipe form.
- The API client's OAuth scope suggestion, SSO browser hint, and the agent-only event-listen hint.
- The negotiated protocol in an `-i` status line: the transport does not expose it, so `-i` prints `HTTP/1.1` (the recorded server speaks HTTP/1.1).
- The User-Agent is `GitHub CLI xsh` rather than the Go build's version string.
