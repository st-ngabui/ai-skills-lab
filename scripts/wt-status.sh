#!/usr/bin/env bash
# List task worktrees with their branch, ports and server status.
# Usage: pnpm wt:ls
# Also flags two worktrees sharing a port, the main cause of cross-task incidents.
set -euo pipefail

ROOT="$(git -C "$(git rev-parse --git-common-dir)/.." rev-parse --show-toplevel)"
cd "$ROOT"

# Node servers on "localhost" may listen on IPv6 only (::1 resolves first in
# the container), so check both loopback addresses.
port_up() {
  (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null || (exec 3<>"/dev/tcp/::1/$1") 2>/dev/null
}
env_value() {
  sed -n "s/^$1=//p" "$2" 2>/dev/null | tail -1
}
# Is any process of the group led by $1 still alive? (same check as wt-done)
group_alive() {
  kill -0 -- "-$1" 2>/dev/null || kill -0 "$1" 2>/dev/null
}
# PID of the process listening on a port: ss on Linux, lsof on macOS
# (empty when neither can tell)
listener_pid() {
  if command -v ss >/dev/null 2>&1; then
    ss -Hltnp "sport = :$1" 2>/dev/null | grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2 || true
  elif command -v lsof >/dev/null 2>&1; then
    lsof -nP -iTCP:"$1" -sTCP:LISTEN -t 2>/dev/null | head -1 || true
  fi
}
pgid_of() {
  ps -o pgid= -p "$1" 2>/dev/null | tr -d ' ' || true
}

# State of one server of a worktree, from its port and the PID wt-new saved:
#   up        port answers and the listener belongs to this worktree's server
#   up?       port answers but no server started by wt-new is running here
#             (started by hand, or some other process)
#   CONFLICT  this worktree's server runs, but another process holds its port
#   starting  this worktree's server runs, port not answering yet (or it hung)
#   down      nothing on the port, no server running
status() {
  local port="$1" pidfile="$2" leader="" alive=false owner owner_pgid
  if [ -z "$port" ]; then echo "-"; return; fi
  if [ -f "$pidfile" ]; then leader="$(cat "$pidfile")"; fi
  if [ -n "$leader" ] && group_alive "$leader"; then alive=true; fi

  if ! port_up "$port"; then
    if [ "$alive" = true ]; then echo "starting"; else echo "down"; fi
    return
  fi
  if [ "$alive" = false ]; then echo "up?"; return; fi

  owner="$(listener_pid "$port")"
  if [ -n "$owner" ]; then
    owner_pgid="$(pgid_of "$owner")"
    if [ -n "$owner_pgid" ] && [ "$owner_pgid" != "$leader" ]; then
      echo "CONFLICT"
      return
    fi
  fi
  echo "up"
}

printf '%-32s %-32s %-16s %-16s\n' "WORKTREE" "BRANCH" "APP" "MOCK"
ALL_PORTS=""
CONFLICTS=""
path=""
branch=""
print_row() {
  [ -n "$path" ] || return 0
  local rel="${path#"$ROOT"/}" port mock app_state mock_state
  [ "$path" = "$ROOT" ] && rel="(main)"
  if [ -f "$path/.env" ]; then
    port="$(env_value PORT "$path/.env")"
    mock="$(env_value MOCK_PORT "$path/.env")"
  else
    port=""
    mock=""
  fi
  ALL_PORTS+="$port"$'\n'"$mock"$'\n'
  app_state="$(status "$port" "$path/.wt/dev.pid")"
  mock_state="$(status "$mock" "$path/.wt/mock.pid")"
  [ "$app_state" = CONFLICT ] && CONFLICTS+="$rel:$port "
  [ "$mock_state" = CONFLICT ] && CONFLICTS+="$rel:$mock "
  printf '%-32s %-32s %-16s %-16s\n' "$rel" "${branch:-(detached)}" \
    "${port:--}:$app_state" "${mock:--}:$mock_state"
}

while IFS= read -r line; do
  case "$line" in
    "worktree "*) print_row; path="${line#worktree }"; branch="" ;;
    "branch "*)   branch="${line#branch refs/heads/}" ;;
  esac
done < <(git worktree list --porcelain)
print_row

echo
echo "up = this worktree's server · up? = port answers, not started by wt:new" \
     "· starting = server runs, port not ready · CONFLICT = another process holds the port"

PROBLEM=false
DUPES="$(grep -v '^$' <<<"$ALL_PORTS" | sort | uniq -d || true)"
if [ -n "$DUPES" ]; then
  echo "WARNING: port(s) assigned to more than one worktree: $(tr '\n' ' ' <<<"$DUPES")" >&2
  PROBLEM=true
fi
if [ -n "$CONFLICTS" ]; then
  echo "WARNING: port held by a process outside the worktree's server: $CONFLICTS" >&2
  PROBLEM=true
fi
if [ "$PROBLEM" = true ]; then
  echo "Log it in docs/worktree/incident-log.md if it caused a problem." >&2
  exit 1
fi
