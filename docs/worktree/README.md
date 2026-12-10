# Parallel tasks with git worktrees

One task = one worktree = one branch, each with its own `node_modules`, build cache,
mock data and ports, so tasks can run side by side without affecting each other.

## Commands (run from the repo root)

| Command                                             | What it does                                                                                                                                                                                                                                                                                                                             |
| --------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `pnpm wt:new <branch> [base]`                       | Creates `.worktrees/<branch>` on a new branch, copies `.env` with its own `PORT`/`MOCK_PORT`, runs `pnpm install --frozen-lockfile` from the shared pnpm store, starts the mock and dev servers in the background, waits until they answer, logs the setup time, and opens a new VS Code window. Run `claude` in that window's terminal. |
| `pnpm wt:ls`                                        | Lists worktrees with branch, ports and server status (`up`, `up?`, `starting`, `CONFLICT`, `down`); fails if two worktrees share a port or another process holds a worktree's port.                                                                                                                                                      |
| `pnpm wt:done <branch> [--into <target>] [--force]` | After the PR is merged: stops the worktree's servers, removes the worktree and deletes the branch if it is merged.                                                                                                                                                                                                                       |
| `pnpm wt:report [--since YYYY-MM-DD]`               | Prints the setup-time table and the PRs merged from worktree branches, as Markdown.                                                                                                                                                                                                                                                      |
| `pnpm wt:test [--e2e]`                              | Self-test of the scripts above, in the dev container: creates two throwaway worktrees, checks ports, servers, mock data isolation, `wt:ls` states and cleanup, then removes everything it created. Run it after changing any `wt-*` script.                                                                                              |

`wt:new` options: `--no-start` (only create and install), `--no-open` (no VS Code window).
Server logs and PIDs are in `.worktrees/<name>/.wt/`.

## What each worktree has of its own

| State                   | How it is isolated                                                                                                                                                                                                                                                    |
| ----------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Dev / mock server ports | Slot `n`: app `4200+n`, mock `3100+n`; ports used by other worktrees or any process are skipped                                                                                                                                                                       |
| `node_modules`          | Installed per worktree (hard links from the shared, content-addressed pnpm store)                                                                                                                                                                                     |
| Angular build cache     | `.angular/cache` inside the worktree                                                                                                                                                                                                                                  |
| Mock data               | `mock/db.json` copied from `mock/db.seed.json` per worktree                                                                                                                                                                                                           |
| Playwright output       | `test-results/`, `playwright-report/` inside the worktree; the config refuses to run in a worktree without its own ports                                                                                                                                              |
| Browser storage         | `localStorage`/`sessionStorage` are per origin, and a different port is a different origin. **Cookies are not separated by port**: when testing cookies by hand, use a separate browser profile or private window per task. Playwright uses a fresh context per test. |

## Evidence for the quality target

Metric: incidents caused by state shared between parallel tasks. Target: zero.

- Setup script PR: _link to the PR_
- Setup times: [setup-times.csv](setup-times.csv) (written by `wt:new`), summary from `pnpm wt:report`
- Parallel work demo: [demo-script.md](demo-script.md), recording: _link_
- Incident log: [incident-log.md](incident-log.md), merged PRs: from `pnpm wt:report`
