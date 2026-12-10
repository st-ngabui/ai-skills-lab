#!/usr/bin/env bash
# Build the evidence tables for the worktree practice from:
#   - docs/worktree/setup-times.csv (one row per `pnpm wt:new`)
#   - merged GitHub PRs whose head branch had a worktree (needs gh)
# Usage: pnpm wt:report [--since YYYY-MM-DD]   (prints Markdown to stdout)
set -euo pipefail

SINCE=""
if [ "${1:-}" = "--since" ]; then SINCE="${2:?--since needs a date}"; fi

ROOT="$(git -C "$(git rev-parse --git-common-dir)/.." rev-parse --show-toplevel)"
CSV="$ROOT/docs/worktree/setup-times.csv"
if [ ! -f "$CSV" ]; then
  echo "No $CSV yet: run pnpm wt:new for a task first." >&2
  exit 1
fi

ROWS="$(tail -n +2 "$CSV" | awk -F, -v since="$SINCE" 'since == "" || substr($1, 1, 10) >= since')"

echo "## Setup time (wt:new until the dev server answers)"
echo
echo "Target: under 180 s per task."
echo
if [ -z "$ROWS" ]; then
  echo "No setup rows${SINCE:+ since $SINCE} yet: run pnpm wt:new for a task first."
  exit 0
fi
echo "| # | Date | Branch | Install (s) | Servers (s) | Total (s) | Packages downloaded | Target met |"
echo "|---|---|---|---|---|---|---|---|"
awk -F, '{ printf "| %d | %s | %s | %s | %s | %s | %s | %s |\n", NR, substr($1,1,16), $2, $4, $5, $6, $7, ($6 < 180 ? "yes" : "NO") }' <<<"$ROWS"
echo
cut -d, -f6 <<<"$ROWS" | grep -v '^$' | sort -n | awk '
  { v[NR] = $1; sum += $1 }
  END {
    if (NR == 0) { print "No rows."; exit }
    med = (NR % 2) ? v[(NR + 1) / 2] : (v[NR / 2] + v[NR / 2 + 1]) / 2
    under = 0; for (i = 1; i <= NR; i++) if (v[i] < 180) under++
    printf "Tasks: %d · min %d s · median %s s · max %d s · mean %.0f s · under 3 min: %d/%d\n",
      NR, v[1], med, v[NR], sum / NR, under, NR
  }'

echo
echo "## PRs merged from worktree branches"
echo
if ! command -v gh >/dev/null 2>&1; then
  echo "(gh not installed: list skipped)"
  exit 0
fi
BRANCHES="$(cut -d, -f2 <<<"$ROWS" | sort -u)"
echo "| PR | Title | Branch | Merged |"
echo "|---|---|---|---|"
gh pr list --state merged --limit 200 \
  --json number,title,headRefName,mergedAt,url \
  --jq '.[] | [.number, .title, .headRefName, .mergedAt, .url] | @tsv' |
while IFS=$'\t' read -r num title head merged url; do
  if grep -qxF "$head" <<<"$BRANCHES"; then
    # A "|" in the title would split the Markdown cell: escape it
    echo "| [#$num]($url) | ${title//|/\\|} | $head | ${merged:0:10} |"
  fi
done
