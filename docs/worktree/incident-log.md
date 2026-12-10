# Shared-state incident log

**Metric:** incidents caused by state shared between parallel tasks.
**Target:** zero.

**Definition.** An incident is any bug or test failure caused by one task affecting another,
such as port conflicts, stale build caches, mixed-up browser storage, or tests interfering
through shared data.

**Measurement period:** YYYY-MM-DD to YYYY-MM-DD

## How to log

Whenever a bug or test failure shows up while more than one worktree is active, check whether
another task caused it (`pnpm wt:ls` for ports, then caches, storage, mock data). Add a row
right away, even when the cause turns out to be something else: mark those "Not an incident"
so the check is on record.

## Incidents

| Date | Task / branch | Symptom | Shared state involved | Incident? | Fix | Prevention |
| ---- | ------------- | ------- | --------------------- | --------- | --- | ---------- |
|      |               |         |                       |           |     |            |

## Near misses found while building the scripts

Found before the measurement period, by testing the scripts; none affected a task.
They show why each safeguard exists.

| Date       | Found by                 | Problem                                                                              | Would have caused                                                                                     | Fix                                                                             |
| ---------- | ------------------------ | ------------------------------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------- |
| 2026-12-09 | Review of `wt-done`      | Removing a worktree left its dev and mock servers running                            | Next worktree on that slot skips the port, or a forgotten server keeps answering on a task's old port | `wt-new` saves server PIDs in `.wt/`; `wt-done` stops their whole process group |
| 2026-12-10 | Review of `stop_servers` | Only the group leader (`pnpm`) was checked, so `ng serve` could outlive it           | Port still held after `wt:done`                                                                       | Wait for, and if needed `SIGKILL`, the whole process group                      |
| 2026-12-10 | Running on macOS host    | `start_bg` wrote PID files to the repo root `.wt/`, not the worktree                 | `wt-done` finds no PIDs and leaves servers running                                                    | PID path made explicit (`$DIR/.wt/`); `setsid` replaced by `set -m`             |
| 2026-12-10 | `pnpm wt:test`           | Port checks only tried `127.0.0.1`; Node servers on `localhost` listen on `::1` only | `wt-new` could give a new task a port already used by another server                                  | Port checks try both `127.0.0.1` and `::1`                                      |

## Weekly review

| Week ending | Worktrees used | Incidents | Notes |
| ----------- | -------------- | --------- | ----- |
|             |                | 0         |       |

## Result

Incidents in the period: **_n_** (target 0).
