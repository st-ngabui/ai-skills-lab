#!/usr/bin/env bash
# Time the git hooks (lefthook.yml) and log one row to docs/enforcement/hook-times.csv.
# pre-commit runs with --all-files: the worst case, every tracked file instead of the staged ones.
# Run it in the dev container, where the hooks run.
# Usage: pnpm enf:hooktime
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
CSV="$ROOT/docs/enforcement/hook-times.csv"
LIMIT_S=30
cd "$ROOT"

# prettier --write and eslint --fix rewrite files: start from a clean tree, so any change is theirs.
if ! git diff --quiet; then
  echo "Unstaged changes in the working tree: commit or stash them first." >&2
  exit 1
fi

now_ms() { date +%s%3N; }

time_hook() {
  local start end
  start="$(now_ms)"
  pnpm exec lefthook run "$@" >/dev/null 2>&1 || { echo "lefthook run $* failed: run it by hand to see why." >&2; exit 1; }
  end="$(now_ms)"
  awk -v ms="$((end - start))" 'BEGIN { printf "%.1f", ms / 1000 }'
}

echo "Timing pre-commit (--all-files)..."
PRE_COMMIT_S="$(time_hook pre-commit --all-files)"
echo "Timing pre-push..."
PRE_PUSH_S="$(time_hook pre-push)"

if ! git diff --quiet; then
  echo "Warning: the pre-commit hook changed files (format or lint autofix). Check git diff." >&2
fi

[ -f "$CSV" ] || echo "date,branch,commit,pre_commit_s,pre_push_s" >"$CSV"
echo "$(date '+%Y-%m-%dT%H:%M:%S'),$(git rev-parse --abbrev-ref HEAD),$(git rev-parse --short HEAD),$PRE_COMMIT_S,$PRE_PUSH_S" >>"$CSV"

MET="$(awk -v s="$PRE_COMMIT_S" -v l="$LIMIT_S" 'BEGIN { print (s < l ? "yes" : "NO") }')"
echo "pre-commit: ${PRE_COMMIT_S}s (target under ${LIMIT_S}s: $MET), pre-push: ${PRE_PUSH_S}s"
echo "Logged to docs/enforcement/hook-times.csv"
[ "$MET" = "yes" ]
