# Level 5 enforcement: four layers of checks

Bad code, leaked secrets and destructive agent commands are stopped by tools, not by people
remembering. Agent hooks and git hooks give fast feedback; CI and the merge policy decide.

## Where each layer lives

| Layer           | Files                                                    | What it does                                                                                                                                                              |
| --------------- | -------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1. Agent hooks  | `.claude/settings.json`, `.claude/hooks/*`               | Blocks destructive commands (`rm -rf`, `--no-verify`, `git config` writes), reads of env files and secrets, printing the environment; asks before pushes and config edits |
| 2. Git hooks    | `lefthook.yml` (installed by `pnpm install`)             | pre-commit on staged files: prettier, eslint, gitleaks. pre-push: typecheck, unit tests                                                                                   |
| 3. CI           | `.github/workflows/ci.yml`                               | lint (+ format), typecheck, test, build, e2e, gitleaks, semgrep, dependency-review: one job per status check                                                              |
| 4. Merge policy | `.github/rulesets/main-protection.json`                  | `main` only through PRs with every CI check green; no force push, no deletion, no bypass (admins included)                                                                |
| Anti-bypass     | `eslint.config.js`, `.github/CODEOWNERS`, `ci.yml` flags | `noInlineConfig` (`eslint-disable` has no effect), every `@ts-*` directive banned, `--disable-nosem`, `--ignore-gitleaks-allow`; config files owned in `CODEOWNERS`       |

The ruleset file is not applied by itself: after changing it, an admin updates the live ruleset
(`gh api -X PUT repos/st-ngabui/ai-skills-lab/rulesets/29660529 --input .github/rulesets/main-protection.json`).

## Metrics

| Metric                                      | Target      | How it is measured                                                                                                  |
| ------------------------------------------- | ----------- | ------------------------------------------------------------------------------------------------------------------- |
| Lint, type or secret findings that reach CI | zero        | Failed `lint`, `typecheck` or `gitleaks` jobs on PR runs: the git hooks should have stopped them. `pnpm enf:report` |
| pre-commit time                             | under 30 s  | `pnpm enf:hooktime` in the dev container (pre-commit on all files, the worst case), logged to `hook-times.csv`      |
| Mechanical comments in human review         | zero per PR | **Not applied yet**: the repo has one person, so there is no separate human reviewer. Turn on when a reviewer joins |

- `pnpm enf:hooktime`: run in the dev container, after changing `lefthook.yml` or adding a slow check.
- `pnpm enf:report [--since YYYY-MM-DD]`: needs `gh`, so run it on the host (`bash scripts/enf-report.sh`). Prints Markdown.
- Each finding that reached CI: note why the hook did not stop it (hook skipped, check missing from the hook, different environment) and fix that cause.

## Not done yet

- **Read-only reviewer agent on every PR**, before the human reviewer, posting blocking comments only. Deferred.
  Until then, run `/code-review` in Claude Code before pushing (not enforced).
- **Review rules for a team** (checks 4.5–4.7, 5.8 of the setup-level-5 checklist): the ruleset asks for 0 approvals,
  because the repo has one collaborator. When a second person gets write access: add them to `CODEOWNERS` and set
  `required_approving_review_count: 1`, `require_code_owner_review: true`, `require_last_push_approval: true`.
