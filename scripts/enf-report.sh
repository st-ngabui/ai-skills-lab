#!/usr/bin/env bash
# Evidence for the Level 5 quality metric and the pre-commit time target, as Markdown:
#   1. lint, type or secret findings that reached CI: failed lint/typecheck/gitleaks jobs on PRs
#      (the git hooks should have stopped them). Target: zero.
#   2. git hook times from docs/enforcement/hook-times.csv (written by pnpm enf:hooktime).
# Needs gh (logged in): run it on the host, not in the dev container.
# Usage: bash scripts/enf-report.sh [--since YYYY-MM-DD]
set -euo pipefail

SINCE=""
if [ "${1:-}" = "--since" ]; then SINCE="${2:?--since needs a date}"; fi

ROOT="$(git rev-parse --show-toplevel)"
CSV="$ROOT/docs/enforcement/hook-times.csv"
GATE_JOBS="lint typecheck gitleaks"

command -v gh >/dev/null 2>&1 || { echo "gh is not installed: run this on the host." >&2; exit 1; }

echo "## Lint, type or secret findings that reached CI"
echo
echo "Target: zero. One row per failed \`lint\`, \`typecheck\` or \`gitleaks\` job on a PR run${SINCE:+ since $SINCE}."
echo

RUNS="$(gh run list --workflow CI --event pull_request --status failure --limit 500 \
  --json databaseId,createdAt,headBranch,displayTitle,url \
  --jq ".[] | select(\"$SINCE\" == \"\" or .createdAt[0:10] >= \"$SINCE\") | [.databaseId, .createdAt[0:16], .headBranch, .displayTitle, .url] | @tsv")"

COUNTED=0
OTHER=""
ROWS=""
while IFS=$'\t' read -r id created branch title url; do
  [ -n "$id" ] || continue
  for job in $(gh run view "$id" --json jobs --jq '.jobs[] | select(.conclusion == "failure") | .name'); do
    case " $GATE_JOBS " in
      *" $job "*)
        COUNTED=$((COUNTED + 1))
        ROWS="$ROWS| $COUNTED | $created | $branch | $title | $job | [run]($url) |"$'\n'
        ;;
      *) OTHER="$OTHER- $created \`$job\` on $branch ([run]($url))"$'\n' ;;
    esac
  done
done <<<"$RUNS"

if [ "$COUNTED" -eq 0 ]; then
  echo "None. Target met."
else
  echo "| # | Date | Branch | PR | Job | Run |"
  echo "|---|---|---|---|---|---|"
  printf '%s' "$ROWS"
  echo
  echo "**$COUNTED finding(s) reached CI. Target missed.** For each: why did the hook not stop it?"
fi

if [ -n "$OTHER" ]; then
  echo
  echo "Other failed jobs (not counted in this metric):"
  echo
  printf '%s' "$OTHER"
fi

echo
echo "## Git hook times"
echo
echo "Target: pre-commit under 30 s. Measured by \`pnpm enf:hooktime\` (pre-commit on all files, the worst case)."
echo
if [ ! -f "$CSV" ] || [ "$(wc -l <"$CSV")" -le 1 ]; then
  echo "No rows yet: run pnpm enf:hooktime in the dev container."
  exit 0
fi
echo "| Date | Branch | Commit | pre-commit (s) | pre-push (s) | Target met |"
echo "|---|---|---|---|---|---|"
tail -n +2 "$CSV" | awk -F, -v since="$SINCE" 'since == "" || substr($1, 1, 10) >= since {
  printf "| %s | %s | %s | %s | %s | %s |\n", substr($1, 1, 16), $2, $3, $4, $5, ($4 < 30 ? "yes" : "NO")
}'
