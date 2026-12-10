#!/usr/bin/env bash
# End-to-end check of the worktree scripts (wt-new, wt-status, wt-done).
# Run from the repo root, inside the dev container:
#   pnpm wt:test          # ~2-4 min
#   pnpm wt:test --e2e    # also runs Playwright in 2 worktrees at once
# Creates branches wt-selftest/a|b|c and removes everything it created at the end
# (worktrees, branches, servers, test processes, rows added to setup-times.csv).
set -uo pipefail

RUN_E2E=false
[ "${1:-}" = "--e2e" ] && RUN_E2E=true

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"
if [ "$(git rev-parse --git-dir)" != "$(git rev-parse --git-common-dir)" ]; then
  echo "Run from the repo root (main worktree)." >&2
  exit 1
fi

A=wt-selftest/a; B=wt-selftest/b; C=wt-selftest/c
DA=.worktrees/wt-selftest-a; DB=.worktrees/wt-selftest-b; DC=.worktrees/wt-selftest-c
for br in $A $B $C; do
  if git show-ref --verify --quiet "refs/heads/$br" || [ -e ".worktrees/${br//\//-}" ]; then
    echo "Branch or worktree $br already exists; remove it first: bash scripts/wt-done.sh $br --force" >&2
    exit 1
  fi
done

PASS=0; FAIL=0; FAILED=()
ok()   { PASS=$((PASS + 1)); echo "  PASS  $1"; }
bad()  { FAIL=$((FAIL + 1)); FAILED+=("$1"); echo "  FAIL  $1"; }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }
# check with a whole shell expression: checkx "name" '[ a ] && [ b ]'
checkx() { local name="$1"; shift; if eval "$1"; then ok "$name"; else bad "$name"; fi; }
section() { echo; echo "== $1"; }

# Node servers on "localhost" may listen on IPv6 only (::1 resolves first in
# the container), so check both loopback addresses.
port_up()  { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null || (exec 3<>"/dev/tcp/::1/$1") 2>/dev/null; }
port_free() { ! port_up "$1"; }
http_ok()  { curl -sf -o /dev/null "$1"; }
env_of()   { sed -n "s/^$1=//p" "$2/.env" | tail -1; }
# wait up to $2 seconds for port $1 to be released
wait_free() { local i; for i in $(seq 1 "$2"); do port_free "$1" && return 0; sleep 1; done; port_free "$1"; }

CSV=docs/worktree/setup-times.csv
CSV_BACKUP="$(mktemp)"
CSV_EXISTED=false
if [ -f "$CSV" ]; then cp "$CSV" "$CSV_BACKUP"; CSV_EXISTED=true; fi
csv_rows() { if [ -f "$CSV" ]; then tail -n +2 "$CSV" | grep -c . || true; else echo 0; fi; }

EXTRA_PIDS=()
cleanup() {
  echo; echo "== Cleanup"
  local p
  for p in "${EXTRA_PIDS[@]:-}"; do [ -n "$p" ] && kill -- "-$p" 2>/dev/null; kill "$p" 2>/dev/null; done
  for br in $A $B $C; do
    if [ -e ".worktrees/${br//\//-}" ] || git show-ref --verify --quiet "refs/heads/$br"; then
      bash scripts/wt-done.sh "$br" --force >/dev/null 2>&1 || echo "  could not clean $br: run bash scripts/wt-done.sh $br --force"
    fi
  done
  if [ "$CSV_EXISTED" = true ]; then cp "$CSV_BACKUP" "$CSV"; else rm -f "$CSV"; fi
  rm -f "$CSV_BACKUP"
  echo "  done (test worktrees, branches, processes and CSV rows removed)"
}
trap cleanup EXIT
set -m   # every background job gets its own process group (like wt-new's servers)

# ---------------------------------------------------------------------------
section "1. wt:new creates worktree A with its own ports and running servers"
ROWS_BEFORE="$(csv_rows)"
START=$(date +%s)
LOG="$(mktemp)"
bash scripts/wt-new.sh $A --no-open > "$LOG" 2>&1
RC=$?
[ $RC -eq 0 ] || { echo "        wt-new output:"; tail -20 "$LOG" | sed 's/^/        /'; }
SETUP_A=$(( $(date +%s) - START ))
check "wt-new exited 0" [ $RC -eq 0 ]
check "worktree folder exists" [ -d "$DA" ]
PA="$(env_of PORT "$DA" 2>/dev/null)"; MA="$(env_of MOCK_PORT "$DA" 2>/dev/null)"
echo "        A: app $PA, mock $MA, setup ${SETUP_A}s"
checkx ".env has its own ports (not 4200/3000)" '[ -n "$PA" ] && [ "$PA" != 4200 ] && [ -n "$MA" ] && [ "$MA" != 3000 ]'
checkx "dev.pid and mock.pid saved in .wt/" '[ -f "$DA/.wt/dev.pid" ] && [ -f "$DA/.wt/mock.pid" ]'
check "app answers on its port" http_ok "http://localhost:$PA"
check "mock answers on its port" http_ok "http://localhost:$MA/users"
check "app proxies /api to its own mock" http_ok "http://localhost:$PA/api/users"
check "one row added to setup-times.csv" [ "$(csv_rows)" -eq $((ROWS_BEFORE + 1)) ]
check "setup under 3 minutes (${SETUP_A}s)" [ "$SETUP_A" -lt 180 ]
check ".wt/ does not show in git status" [ -z "$(git -C "$DA" status --porcelain)" ]

# ---------------------------------------------------------------------------
section "2. wt:new creates worktree B in parallel, on different ports"
bash scripts/wt-new.sh $B --no-open > "$LOG" 2>&1
RC=$?
check "wt-new B exited 0" [ $RC -eq 0 ]
[ $RC -eq 0 ] || { echo "        wt-new output:"; tail -20 "$LOG" | sed 's/^/        /'; }
PB="$(env_of PORT "$DB" 2>/dev/null)"; MB="$(env_of MOCK_PORT "$DB" 2>/dev/null)"
echo "        B: app $PB, mock $MB"
checkx "B ports differ from A" '[ -n "$PB" ] && [ "$PB" != "$PA" ] && [ "$MB" != "$MA" ]'
checkx "A and B apps both answer" 'http_ok "http://localhost:$PA" && http_ok "http://localhost:$PB"'

# Each mock has its own data: change A's data, B's must not change
# (json-server generates its own ids, so look the record up by a unique name)
MARK="selftest-$$"
curl -sf -X POST -H 'Content-Type: application/json' -d "{\"name\":\"$MARK\"}" \
  "http://localhost:$MA/users" > /dev/null
checkx "data written to A's mock is not in B's mock" \
  'curl -sf "http://localhost:$MA/users" | grep -q "$MARK" && ! curl -sf "http://localhost:$MB/users" | grep -q "$MARK"'

# ---------------------------------------------------------------------------
section "3. wt:ls shows both worktrees up, no conflict"
OUT="$(bash scripts/wt-status.sh 2>&1)"; RC=$?
echo "$OUT" | sed 's/^/        /'
check "wt-status exited 0" [ $RC -eq 0 ]
check "A shows $PA:up and $MA:up" grep -q "wt-selftest-a .*$PA:up .*$MA:up" <<<"$OUT"
check "B shows $PB:up and $MB:up" grep -q "wt-selftest-b .*$PB:up .*$MB:up" <<<"$OUT"

# ---------------------------------------------------------------------------
section "4. wt:ls flags two worktrees with the same port"
cp "$DB/.env" "$DB/.env.bak"
sed "s/^PORT=.*/PORT=$PA/" "$DB/.env.bak" > "$DB/.env"
OUT="$(bash scripts/wt-status.sh 2>&1)"; RC=$?
mv "$DB/.env.bak" "$DB/.env"
check "wt-status exited 1" [ $RC -eq 1 ]
check "warning names port $PA" grep -q "more than one worktree: $PA" <<<"$OUT"

# ---------------------------------------------------------------------------
section "5. Server states: up? / starting / CONFLICT / down"
eval "$(sed -n '/^port_up()/,/^}/p;/^group_alive()/,/^}/p;/^listener_pid()/,/^}/p;/^pgid_of()/,/^}/p;/^status()/,/^}/p' scripts/wt-status.sh)"
T="$(mktemp -d)"
sleep 120 & echo $! > "$T/fake.pid"; EXTRA_PIDS+=($!)          # a "server" of a worktree
python3 -m http.server 4299 > /dev/null 2>&1 & EXTRA_PIDS+=($!) # another process on 4299
for i in $(seq 1 20); do port_up 4299 && break; sleep 0.25; done
S="$(status 4299 "$T/none.pid")";  check "up?      (port used, no server of ours): got $S" [ "$S" = "up?" ]
S="$(status 4298 "$T/fake.pid")";  check "starting (our server, port not ready): got $S" [ "$S" = "starting" ]
S="$(status 4299 "$T/fake.pid")";  check "CONFLICT (our server, port held by another): got $S" [ "$S" = "CONFLICT" ]
S="$(status 4297 "$T/none.pid")";  check "down     (nothing): got $S" [ "$S" = "down" ]
S="$(status "$PA" "$DA/.wt/dev.pid")"; check "up       (A's real dev server): got $S" [ "$S" = "up" ]
for p in "${EXTRA_PIDS[@]}"; do kill -- "-$p" 2>/dev/null; done; EXTRA_PIDS=(); rm -rf "$T"

# ---------------------------------------------------------------------------
if [ "$RUN_E2E" = true ]; then
  section "6. Playwright in A and B at the same time"
  (cd "$DA" && pnpm exec playwright test --reporter=line > .wt/e2e.log 2>&1) & E1=$!
  (cd "$DB" && pnpm exec playwright test --reporter=line > .wt/e2e.log 2>&1) & E2=$!
  wait $E1; R1=$?; wait $E2; R2=$?
  check "e2e passes in A" [ $R1 -eq 0 ]
  check "e2e passes in B" [ $R2 -eq 0 ]
  [ $R1 -eq 0 ] || tail -20 "$DA/.wt/e2e.log"
  [ $R2 -eq 0 ] || tail -20 "$DB/.wt/e2e.log"
else
  section "6. Playwright (skipped; run with --e2e)"
fi

# ---------------------------------------------------------------------------
section "7. wt:done refuses uncommitted work and leaves servers running"
echo "draft" > "$DB/selftest-draft.txt"
bash scripts/wt-done.sh $B > /dev/null 2>&1; RC=$?
check "wt-done B without --force exited non-zero" [ $RC -ne 0 ]
check "B folder still there" [ -d "$DB" ]
check "B app still up" http_ok "http://localhost:$PB"

# ---------------------------------------------------------------------------
section "8. wt:done stops servers, frees ports, removes worktree and branch"
bash scripts/wt-done.sh $A > /dev/null 2>&1
check "wt-done A exited 0" [ $? -eq 0 ]
check "A app port $PA freed" wait_free "$PA" 15
check "A mock port $MA freed" wait_free "$MA" 15
check "A folder removed" [ ! -e "$DA" ]
check "A branch deleted (no commits)" bash -c "! git show-ref --verify --quiet refs/heads/$A"
check "B still up after A removed" http_ok "http://localhost:$PB"

bash scripts/wt-done.sh $B --force > /dev/null 2>&1
check "wt-done B --force exited 0" [ $? -eq 0 ]
check "B ports $PB/$MB freed" bash -c "$(declare -f port_up port_free wait_free); wait_free $PB 15 && wait_free $MB 15"
check "B folder removed" [ ! -e "$DB" ]

# ---------------------------------------------------------------------------
section "9. wt:new skips a slot whose port is busy"
# First slot wt-new would pick now (same rule as wt-new)
USED="$(cat .worktrees/*/.env 2>/dev/null | sed -n 's/^\(MOCK_\)\{0,1\}PORT=//p' || true)"
NEXT=""
for n in $(seq 1 50); do
  p=$((4200 + n)); m=$((3100 + n))
  grep -qx -e "$p" -e "$m" <<<"$USED" && continue
  port_up "$p" && continue; port_up "$m" && continue
  NEXT=$n; break
done
python3 -m http.server $((4200 + NEXT)) > /dev/null 2>&1 & EXTRA_PIDS+=($!)
for i in $(seq 1 20); do port_up $((4200 + NEXT)) && break; sleep 0.25; done
OUT="$(bash scripts/wt-new.sh $C --no-start --no-open 2>&1)"
PC="$(env_of PORT "$DC" 2>/dev/null)"
check "slot $NEXT reported as skipped" grep -q "Slot $NEXT skipped" <<<"$OUT"
checkx "C got another port ($PC, not $((4200 + NEXT)))" '[ -n "$PC" ] && [ "$PC" != $((4200 + NEXT)) ]'
check "--no-start: no servers, no CSV row for C" bash -c "! grep -q ',$C,' $CSV 2>/dev/null && [ ! -f $DC/.wt/dev.pid ]"

# ---------------------------------------------------------------------------
echo
echo "== Result: $PASS passed, $FAIL failed"
if [ "$FAIL" -gt 0 ]; then
  printf '  - %s\n' "${FAILED[@]}"
  exit 1
fi
