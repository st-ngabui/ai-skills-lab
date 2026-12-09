#!/usr/bin/env bash
# Create an isolated worktree for one task (L4: one task = one worktree = one branch).
# Usage: pnpm wt:new <branch> [base]    e.g. pnpm wt:new feature/auth main
set -euo pipefail

BRANCH="${1:?Usage: wt-new <branch> [base]}"
BASE="${2:-main}"

# Must run from the main worktree (repo root), never from a linked worktree
ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"
if [ "$(git rev-parse --git-dir)" != "$(git rev-parse --git-common-dir)" ]; then
  echo "Run this from the repo root (main worktree), not from a linked worktree." >&2
  exit 1
fi

# feature/auth -> .worktrees/feature-auth
NAME="${BRANCH//\//-}"
DIR=".worktrees/$NAME"
if [ -e "$DIR" ]; then
  echo "Worktree already exists: $DIR" >&2
  exit 1
fi

# Is something listening on this port right now? (any process, not only worktrees)
# Uses bash's /dev/tcp: the connection succeeds only if a server accepts it.
port_in_use() {
  (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null
}

# Pick the first free port slot: skip ports assigned to other worktrees
# (even if not running) and ports currently in use by any process
USED_PORTS="$(cat .worktrees/*/.env 2>/dev/null | sed -n 's/^\(MOCK_\)\{0,1\}PORT=//p' || true)"
SLOT=""
for n in $(seq 1 50); do
  p=$((4200 + n))
  m=$((3100 + n))
  if grep -qx -e "$p" -e "$m" <<<"$USED_PORTS"; then
    continue
  fi
  if port_in_use "$p" || port_in_use "$m"; then
    echo "Slot $n skipped: port $p or $m is in use by another process." >&2
    continue
  fi
  SLOT="$n"
  break
done
if [ -z "$SLOT" ]; then
  echo "No free port slot (1-50)." >&2
  exit 1
fi
PORT=$((4200 + SLOT))
MOCK_PORT=$((3100 + SLOT))

# Create the worktree (reuse the branch if it already exists)
mkdir -p .worktrees
if git show-ref --verify --quiet "refs/heads/$BRANCH"; then
  if [ -n "${2:-}" ]; then
    echo "Warning: branch '$BRANCH' already exists; ignoring base '$BASE'." >&2
  fi
  git worktree add "$DIR" "$BRANCH"
  BRANCH_INFO="$BRANCH (existing branch)"
else
  git worktree add "$DIR" -b "$BRANCH" "$BASE"
  # Remember the base so wt-done can check the merge against the right branch
  # (stored in .git/config; git removes it when the branch is deleted)
  git config "branch.$BRANCH.wtBase" "$BASE"
  # ...and the commit it started at, so wt-done can tell "no commits yet"
  # apart from "merged" (an empty branch is trivially an ancestor of its base)
  git config "branch.$BRANCH.wtStart" "$(git rev-parse "$BRANCH")"
  BRANCH_INFO="$BRANCH (new, from $BASE)"
fi

# Per-worktree .env with unique ports
sed -e "s/^PORT=.*/PORT=$PORT/" \
    -e "s/^MOCK_PORT=.*/MOCK_PORT=$MOCK_PORT/" \
    .env.example > "$DIR/.env"

# Copy git-ignored local files that each worktree needs
for f in .claude/settings.local.json; do
  if [ -f "$f" ]; then
    mkdir -p "$DIR/$(dirname "$f")"
    cp "$f" "$DIR/$f"
  fi
done

# Install dependencies from the shared pnpm store (volume)
(cd "$DIR" && pnpm install --frozen-lockfile)

cat <<EOF

Worktree ready
  Path:   $DIR
  Branch: $BRANCH_INFO
  App:    http://localhost:$PORT
  Mock:   http://localhost:$MOCK_PORT

Next:
  Open $ROOT/$DIR in VS Code (File > Open Folder), then:
  pnpm mock   |   pnpm start   |   pnpm exec playwright test
EOF