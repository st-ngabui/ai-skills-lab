# Parallel work demo (2–3 minutes)

Goal: show 2–3 tasks running at the same time in separate worktrees, each with its own dev
server on its own port, with no conflicts.

## Before recording

- Pick 2–3 real tasks (or small visible changes, such as a different heading per branch).
- Warm the pnpm store once (`pnpm install` in the root) so setup times are realistic.
- Close other dev servers; check with `pnpm wt:ls`.

## Steps

1. In the root terminal, create the worktrees one after another:
   `pnpm wt:new feat/demo-a`, `pnpm wt:new feat/demo-b`, `pnpm wt:new feat/demo-c`.
   Point out the "Worktree ready in Ns" line and the ports for each.
2. `pnpm wt:ls`: three worktrees, three different app/mock ports, all `up`.
3. In each VS Code window, run `claude` and give it the task (or show the change already made).
4. Open `http://localhost:4201`, `:4202`, `:4203` side by side: each shows its own branch's change,
   and each updates live when its files change.
5. Run `pnpm exec playwright test` in all three worktree terminals at the same time: all pass.
6. `pnpm wt:done feat/demo-c --force`: its servers stop and the folder is removed;
   `pnpm wt:ls` shows the other two still `up`.
7. Show `docs/worktree/setup-times.csv` with the new rows.

Save the recording link in [README.md](README.md).
