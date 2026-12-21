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

Each step is differential-tested against the Go fork on recorded HTTP exchanges, replayed offline. That covers flags, `--json` output, exit statuses, error text, pagination, host selection and credential precedence. The HTTP, OAuth and record-and-replay code is shared with iac's Google engine through a typed GitHub SDK, which Niceforge can use too.

## Open decision: `--jq`

`--jq` appears in 236 uses of `gh api` alone, and the Go fork evaluates it with gojq. A pure XSH `gh` needs a jq engine. The options are the owned `jaq` fork as a library or a subprocess, or an XSH evaluator of the subset the fleet uses. The audit's list of `--jq` expressions decides which one to choose before GH0 starts.
