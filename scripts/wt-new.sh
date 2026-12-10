#!/usr/bin/env bash
# Create an isolated worktree for one task (L4: one task = one worktree = one branch).
# Usage: pnpm wt:new <branch> [base] [--no-start] [--no-open]
#   e.g. pnpm wt:new feature/auth main
#   --no-start  only create the worktree and install deps (no servers, no timing row)
#   --no-open   do not open a new VS Code window
#
# Steps: worktree + branch -> .env with its own ports -> pnpm install from the
# shared store -> mock + dev server in the background -> wait until ready ->
# log setup time to docs/worktree/setup-times.csv -> open VS Code (run claude there).
set -euo pipefail

START_TS=$(date +%s)

USAGE="Usage: wt-new <branch> [base] [--no-start] [--no-open]"
POSITIONAL=()
START_SERVERS=true
OPEN_EDITOR=true
while [ $# -gt 0 ]; do
  case "$1" in
    --no-start) START_SERVERS=false; shift ;;
    --no-open)  OPEN_EDITOR=false; shift ;;
    -*) echo "Unknown option: $1" >&2; echo "$USAGE" >&2; exit 1 ;;
    *)  POSITIONAL+=("$1"); shift ;;
  esac
done
BRANCH="${POSITIONAL[0]:?$USAGE}"
BASE_GIVEN="${POSITIONAL[1]:-}"
BASE="${BASE_GIVEN:-main}"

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
# Node servers on "localhost" may listen on IPv6 only (::1 resolves first in
# the container), so check both loopback addresses.
port_in_use() {
  (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null || (exec 3<>"/dev/tcp/::1/$1") 2>/dev/null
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
  if [ -n "$BASE_GIVEN" ]; then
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

# Runtime files of this worktree (logs, PIDs). The folder ignores itself, so it
# never shows up in git status, whatever .gitignore the base branch has.
WT="$DIR/.wt"
mkdir -p "$WT"
echo '*' > "$WT/.gitignore"

# --- .env -------------------------------------------------------------------
# Copy the root .env (keeps every other variable), else start from .env.example,
# then give this worktree its own ports.
ENV_FILE="$DIR/.env"
if [ -f .env ]; then
  cp .env "$ENV_FILE"
  ENV_SRC=".env"
else
  cp .env.example "$ENV_FILE"
  ENV_SRC=".env.example"
fi
set_env() {
  local key="$1" val="$2"
  if grep -q "^$key=" "$ENV_FILE"; then
    # No sed -i: GNU and BSD/macOS sed disagree on its syntax
    sed "s/^$key=.*/$key=$val/" "$ENV_FILE" > "$ENV_FILE.tmp" && mv "$ENV_FILE.tmp" "$ENV_FILE"
  else
    # Make sure the file ends with a newline before appending
    if [ -s "$ENV_FILE" ] && [ -n "$(tail -c1 "$ENV_FILE")" ]; then echo >> "$ENV_FILE"; fi
    echo "$key=$val" >> "$ENV_FILE"
  fi
}
set_env PORT "$PORT"
set_env MOCK_PORT "$MOCK_PORT"
# Guard: a worktree must never fall back to the main ports (4200/3000)
if ! grep -qx "PORT=$PORT" "$ENV_FILE" || ! grep -qx "MOCK_PORT=$MOCK_PORT" "$ENV_FILE"; then
  echo "Failed to write ports to $ENV_FILE" >&2
  exit 1
fi

# Copy git-ignored local files that each worktree needs
for f in .claude/settings.local.json; do
  if [ -f "$f" ]; then
    mkdir -p "$DIR/$(dirname "$f")"
    cp "$f" "$DIR/$f"
  fi
done

# --- Dependencies -----------------------------------------------------------
# Install from the shared pnpm store (volume); keep the output to count downloads
(cd "$DIR" && pnpm install --frozen-lockfile) 2>&1 | tee "$WT/install.log"
INSTALL_TS=$(date +%s)
# pnpm prints "... reused N, downloaded M, added K ..."; M > 0 means the store was cold
DOWNLOADED="$(grep -o 'downloaded [0-9]*' "$WT/install.log" | tail -1 | grep -o '[0-9]*' || true)"
DOWNLOADED="${DOWNLOADED:-0}"

open_editor() {
  if [ "$OPEN_EDITOR" = true ] && command -v code >/dev/null 2>&1; then
    code -n "$ROOT/$DIR" || echo "Could not open VS Code; open $ROOT/$DIR yourself." >&2
  fi
}

if [ "$START_SERVERS" = false ]; then
  open_editor
  cat <<EOF

Worktree ready (servers not started)
  Path:   $DIR
  Branch: $BRANCH_INFO
  .env:   from $ENV_SRC, PORT=$PORT, MOCK_PORT=$MOCK_PORT

Next, in the worktree: pnpm mock | pnpm start | claude
EOF
  exit 0
fi

# --- Servers ----------------------------------------------------------------
# Each server leads its own process group, so wt-done can stop the whole tree
# (pnpm -> ng/json-server -> esbuild workers) with one signal. `set -m` (job
# control) gives every background job its own group, on Linux and macOS alike
# (setsid does not exist on macOS).
start_bg() {
  local name="$1"; shift
  (set -m; cd "$DIR" && nohup "$@" > ".wt/$name.log" 2>&1 < /dev/null & echo $! > "$DIR/.wt/$name.pid")
}
start_bg mock pnpm mock
start_bg dev pnpm start

wait_ready() {
  local url="$1" deadline=$(( $(date +%s) + 180 ))
  until curl -sf -o /dev/null "$url"; do
    if [ "$(date +%s)" -ge "$deadline" ]; then
      return 1
    fi
    sleep 1
  done
}
if ! wait_ready "http://localhost:$MOCK_PORT/users"; then
  echo "Mock server did not become ready in 180s. Last lines of $WT/mock.log:" >&2
  tail -20 "$WT/mock.log" >&2
  exit 1
fi
if ! wait_ready "http://localhost:$PORT"; then
  echo "Dev server did not become ready in 180s. Last lines of $WT/dev.log:" >&2
  tail -20 "$WT/dev.log" >&2
  exit 1
fi
READY_TS=$(date +%s)

INSTALL_S=$((INSTALL_TS - START_TS))
READY_S=$((READY_TS - INSTALL_TS))
TOTAL_S=$((READY_TS - START_TS))

# --- Timing log (evidence: setup time per task) -------------------------------
CSV="$ROOT/docs/worktree/setup-times.csv"
mkdir -p "$(dirname "$CSV")"
if [ ! -f "$CSV" ]; then
  echo "date,branch,slot,install_s,ready_s,total_s,downloaded" > "$CSV"
fi
echo "$(date +%Y-%m-%dT%H:%M:%S%z),$BRANCH,$SLOT,$INSTALL_S,$READY_S,$TOTAL_S,$DOWNLOADED" >> "$CSV"

open_editor

TARGET_NOTE="within the 3-minute target"
if [ "$TOTAL_S" -ge 180 ]; then TARGET_NOTE="OVER the 3-minute target"; fi

cat <<EOF

Worktree ready in ${TOTAL_S}s ($TARGET_NOTE: install ${INSTALL_S}s, servers ${READY_S}s)
  Path:   $DIR
  Branch: $BRANCH_INFO
  .env:   from $ENV_SRC
  App:    http://localhost:$PORT
  Mock:   http://localhost:$MOCK_PORT
  Logs:   $WT/dev.log, $WT/mock.log

Next:
  In the new VS Code window (or: code -n $ROOT/$DIR), open a terminal and run: claude
  Tests:  pnpm exec playwright test   (reuses this worktree's servers)
  Status: pnpm wt:ls     Cleanup after merge: pnpm wt:done $BRANCH
EOF
