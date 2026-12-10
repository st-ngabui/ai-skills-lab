#!/usr/bin/env bash
# Remove a task worktree and its branch after the PR is merged (L4: prune after every merge).
# Usage: pnpm wt:done <branch> [--into <target>] [--force]
#   --into   branch the PR was merged into (default: the base wt-new recorded, else main)
#   --force  discard uncommitted changes and delete the branch even if not merged
set -euo pipefail

USAGE="Usage: wt-done <branch> [--into <target>] [--force]"
BRANCH="${1:?$USAGE}"
shift
FORCE=""
INTO=""
while [ $# -gt 0 ]; do
  case "$1" in
    --force) FORCE="--force"; shift ;;
    --into)  INTO="${2:?--into needs a branch name}"; shift 2 ;;
    *) echo "Unknown option: $1" >&2; echo "$USAGE" >&2; exit 1 ;;
  esac
done

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"
if [ "$(git rev-parse --git-dir)" != "$(git rev-parse --git-common-dir)" ]; then
  echo "Run this from the repo root (main worktree), not from a linked worktree." >&2
  exit 1
fi

NAME="${BRANCH//\//-}"
DIR=".worktrees/$NAME"
BRANCH_EXISTS=false
if git show-ref --verify --quiet "refs/heads/$BRANCH"; then
  BRANCH_EXISTS=true
fi

if [ ! -d "$DIR" ] && [ "$BRANCH_EXISTS" = false ]; then
  echo "Nothing to clean up: no worktree $DIR and no local branch $BRANCH." >&2
  exit 1
fi

# Branch the PR was merged into: --into, else the base recorded by wt-new, else main
if [ -n "$INTO" ]; then
  TARGET="$INTO"
else
  TARGET="$(git config --get "branch.$BRANCH.wtBase" || echo main)"
fi
if ! git rev-parse --verify --quiet "$TARGET" >/dev/null &&
   ! git rev-parse --verify --quiet "origin/$TARGET" >/dev/null; then
  echo "Target branch '$TARGET' not found locally or on origin." >&2
  exit 1
fi

# --- Worktree ---------------------------------------------------------------
# Stop the mock/dev servers of a worktree, using the PIDs wt-new saved in .wt/
# Is any process of the group led by $1 still alive? The leader (pnpm) can exit
# before its children (ng serve, esbuild), which would keep holding the port.
group_alive() {
  kill -0 -- "-$1" 2>/dev/null || kill -0 "$1" 2>/dev/null
}

stop_servers() {
  local dir="$1" pidfile pid i
  for pidfile in "$dir"/.wt/*.pid; do
    [ -f "$pidfile" ] || continue
    pid="$(cat "$pidfile")"
    if [ -n "$pid" ] && group_alive "$pid"; then
      # Negative PID = the whole process group (pnpm, ng serve, esbuild, ...)
      kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
      for i in $(seq 1 10); do
        group_alive "$pid" || break
        sleep 1
      done
      if group_alive "$pid"; then
        kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null || true
      fi
      echo "Stopped $(basename "$pidfile" .pid) server (pid $pid)"
    fi
    rm -f "$pidfile"
  done
}

if [ -d "$DIR" ]; then
  # Refuse to discard uncommitted work unless --force is given
  # (ignored files like .env and node_modules do not count)
  if [ -n "$(git -C "$DIR" status --porcelain)" ] && [ "$FORCE" != "--force" ]; then
    echo "Uncommitted changes in $DIR:" >&2
    git -C "$DIR" status --short >&2
    echo "Commit/push them first, or re-run with --force to discard." >&2
    exit 1
  fi

  # Stop the servers wt-new started (each leads its own process group)
  stop_servers "$DIR"

  # Remove the worktree folder and its metadata
  if [ "$FORCE" = "--force" ]; then
    git worktree remove --force "$DIR"
  else
    git worktree remove "$DIR"
  fi
  echo "Removed worktree $DIR"
else
  # Worktree already gone (e.g. a previous run stopped at the branch step)
  echo "Worktree $DIR not found; cleaning up the branch only."
fi

# --- Branch -----------------------------------------------------------------
# Is $BRANCH merged into $1? Handles:
#   - normal/fast-forward merges: the branch tip is an ancestor of $1
#   - rebase merges: every branch commit has an equivalent commit on $1
#   - squash merges: a commit on $1 carries the same combined diff as the branch
merged_into() {
  local target="$1" cherries base squashed
  git rev-parse --verify --quiet "$target" >/dev/null || return 1

  # Normal merge
  git merge-base --is-ancestor "$BRANCH" "$target" && return 0

  # Rebase merge: git cherry marks commits already on $target with "-".
  # Output is captured first (no pipe) so grep exiting early cannot cause a
  # SIGPIPE that pipefail would turn into a false "merged".
  cherries="$(git cherry "$target" "$BRANCH")"
  if [ -n "$cherries" ] && ! grep -q '^+' <<<"$cherries"; then
    return 0
  fi

  # Squash merge: rebuild the branch as one commit and look for it on $target
  base="$(git merge-base "$target" "$BRANCH")" || return 1
  squashed="$(git commit-tree "$BRANCH^{tree}" -p "$base" -m squash-check)"
  [[ "$(git cherry "$target" "$squashed")" == -* ]]
}

if [ "$BRANCH_EXISTS" = true ]; then
  # Commit the branch started at (recorded by wt-new; absent for older/reused branches)
  START="$(git config --get "branch.$BRANCH.wtStart" || true)"
  if [ -n "$START" ] && [ "$(git rev-parse "$BRANCH")" = "$START" ]; then
    # Still at its starting commit: nothing was committed, so nothing to merge
    # or lose. Checked first because such a branch also looks "merged".
    echo "Branch $BRANCH has no commits of its own (never worked on); deleting it."
    git branch -D "$BRANCH"
  elif merged_into "$TARGET" || merged_into "origin/$TARGET"; then
    echo "Branch $BRANCH is merged into $TARGET."
    # Merge already verified above; -D because -d compares against the
    # upstream/HEAD, which does not recognise squash merges.
    git branch -D "$BRANCH"
  elif [ "$FORCE" = "--force" ]; then
    echo "Branch $BRANCH is not merged into $TARGET; deleting anyway (--force)." >&2
    git branch -D "$BRANCH"
  else
    echo "Branch $BRANCH is not merged into $TARGET or origin/$TARGET; kept it." >&2
    echo "If the PR is merged:" >&2
    echo "  - into $TARGET: run 'git fetch origin' and re-run" >&2
    echo "  - into another branch: re-run with --into <branch>" >&2
    echo "  - or delete it yourself: git branch -D $BRANCH" >&2
  fi
fi

# Remote branch is not touched; just point it out
if git show-ref --verify --quiet "refs/remotes/origin/$BRANCH"; then
  echo "Remote branch origin/$BRANCH still exists (as of the last fetch)."
  echo "  Delete it with: git push origin --delete $BRANCH"
fi

# Clean up stale worktree metadata
git worktree prune
echo "Done. Remaining worktrees:"
git worktree list
