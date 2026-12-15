#!/usr/bin/env bash
# PreToolUse guard for the Bash tool.
# Blocks destructive commands, commands that skip the git hooks or change git's config,
# and commands that touch env files (secrets).
# Reads the hook JSON on stdin. Exit 0 = allow, exit 2 = block (stderr is shown to the agent).
set -uo pipefail

# Without jq the input can't be read: block every command instead of letting them all through.
command -v jq >/dev/null 2>&1 || {
  echo "Blocked by .claude/hooks/guard-bash.sh: jq is not installed, so this command can't be checked. Ask the user to install it: brew install jq" >&2
  exit 2
}

input="$(cat)"
cmd="$(jq -r '.tool_input.command // empty' <<<"$input")"
[ -z "$cmd" ] && exit 0

. "$(dirname "$0")/env-names.sh"

block() {
  echo "Blocked by .claude/hooks/guard-bash.sh: $1" >&2
  exit 2
}

# Start of a command: line start, after ; & | ( ` {, or after a keyword or wrapper that runs the
# next word as a command (do rm, then rm, xargs rm, find -exec rm, sudo rm, env rm, ...).
# Then any VAR=value words (FOO=1 git commit); after a wrapper also its options (xargs -0 rm).
V='([A-Za-z_][A-Za-z0-9_]*=[^[:space:];&|]*[[:space:]]+)*'
W='(-[^[:space:];&|]*[[:space:]]+|[A-Za-z_][A-Za-z0-9_]*=[^[:space:];&|]*[[:space:]]+)*'
WRAP='do|then|else|elif|xargs|-exec|-execdir|-ok|exec|command|builtin|env|nohup|time|nice|sudo|doas'
S="((^|[;&|(\`{])[[:space:]]*${V}|(^|[[:space:];&|(\`{])(${WRAP})[[:space:]]+${W})"
# rm, also as /bin/rm or \rm.
RM="${S}"'([^[:space:];&|]*/)?\\?rm'
# git plus global options before the subcommand (git -C dir, git -c key=value, git --no-pager).
GIT="${S}"'([^[:space:];&|]*/)?git([[:space:]]+-[^[:space:];&|]+([[:space:]]+[^-[:space:];&|][^[:space:];&|]*)?)*[[:space:]]+'

# 1. Destructive commands
if grep -qE "${RM}[[:space:]]" <<<"$cmd"; then
  if grep -qE "${RM}[[:space:]]+([^;&|]*[[:space:]])?-[a-zA-Z]*([rR][a-zA-Z]*f|f[a-zA-Z]*[rR])" <<<"$cmd" ||
     { grep -qE "${RM}[[:space:]]+([^;&|]*[[:space:]])?(-[a-zA-Z]*[rR]|--recursive)([[:space:]]|$)" <<<"$cmd" &&
       grep -qE "${RM}[[:space:]]+([^;&|]*[[:space:]])?(-[a-zA-Z]*f|--force)([[:space:]]|$)" <<<"$cmd"; }; then
    block "'rm -rf' is not allowed. Ask the user to do it."
  fi
fi

if grep -qE "${GIT}push[[:space:]]+([^;&|]*[[:space:]])?(--force[a-z-]*|-[a-zA-Z]*f([[:space:]]|$)|\+[^[:space:]]+)" <<<"$cmd"; then
  block "force push is not allowed. Push normally and open a pull request."
fi

if grep -qE "${GIT}reset[[:space:]][^;&|]*--hard" <<<"$cmd"; then
  block "'git reset --hard' discards work and is not allowed. Use 'git stash' or ask the user."
fi

# git clean -f deletes untracked files (-n / --dry-run only lists them).
if grep -qE "${GIT}clean[[:space:]]+([^;&|]*[[:space:]])?(-[a-zA-Z]*f[a-zA-Z]*|--force)([[:space:]]|$)" <<<"$cmd"; then
  block "'git clean -f' deletes untracked files and is not allowed. Run 'git clean -n' to list them and ask the user."
fi

# Discarding every change in the working tree: git checkout -f, git checkout [--] ., git restore .
# (git restore --staged only unstages and stays allowed, unless --worktree is also given).
WHOLE_TREE='(\.|\./|:/|\*)([[:space:]]|$)'
if grep -qE "${GIT}checkout[[:space:]]+([^;&|]*[[:space:]])?((-[a-zA-Z]*f[a-zA-Z]*|--force)([[:space:]]|$)|${WHOLE_TREE})" <<<"$cmd"; then
  block "'git checkout' that discards changes is not allowed. Use 'git stash' or ask the user."
fi
if grep -qE "${GIT}restore[[:space:]]+([^;&|]*[[:space:]])?${WHOLE_TREE}" <<<"$cmd"; then
  if ! grep -qE "${GIT}restore[[:space:]]+([^;&|]*[[:space:]])?(--staged|-S)([[:space:]]|$)" <<<"$cmd" ||
     grep -qE "${GIT}restore[[:space:]]+([^;&|]*[[:space:]])?(--worktree|-W)([[:space:]]|$)" <<<"$cmd"; then
    block "'git restore .' discards every change and is not allowed. Use 'git stash' or ask the user."
  fi
fi

# Dropping stashes or force-deleting a branch loses work that may exist nowhere else.
if grep -qE "${GIT}stash[[:space:]]+(clear|drop)([[:space:]]|$)" <<<"$cmd"; then
  block "'git stash clear/drop' is not allowed. Ask the user."
fi
BR="${GIT}branch[[:space:]]+([^;&|]*[[:space:]])?"
if grep -qE "${BR}-[a-zA-Z]*D[a-zA-Z]*([[:space:]]|$)" <<<"$cmd" ||
   { grep -qE "${BR}(-[a-zA-Z]*d[a-zA-Z]*|--delete)([[:space:]]|$)" <<<"$cmd" &&
     grep -qE "${BR}(-[a-zA-Z]*f[a-zA-Z]*|--force)([[:space:]]|$)" <<<"$cmd"; }; then
  block "force-deleting a branch is not allowed. Use 'git branch -d' (merged branches only) or ask the user."
fi
# git update-ref -d deletes a ref without checking that it is merged, like git branch -D.
if grep -qE "${GIT}update-ref[[:space:]]+([^;&|]*[[:space:]])?(-d|--delete)([[:space:]]|$)" <<<"$cmd"; then
  block "'git update-ref -d' deletes a ref without checking it is merged. Use 'git branch -d' or ask the user."
fi

# find -delete removes everything it matches, like rm -rf.
if grep -qE "${S}([^[:space:];&|]*/)?find[[:space:]][^;&|]*-delete([[:space:]]|$)" <<<"$cmd"; then
  block "'find -delete' is not allowed. Ask the user."
fi

# rm -r without -f on the repo, its parent, the root, home or .git: without a terminal,
# rm deletes read-only files without asking, so -f isn't needed to wipe them.
RMR='(-[a-zA-Z]*[rR][a-zA-Z]*|--recursive)'
RMT='(\.|\./|\.\.|\.\./|/|/\*|~|~/|\$HOME|\$\{HOME\}|\.git|\.git/|\*|\./\*)'
if grep -qE "${RM}[[:space:]]+([^;&|]*[[:space:]])?${RMR}[[:space:]]+([^;&|]*[[:space:]])?${RMT}([[:space:];&|)]|$)" <<<"$cmd" ||
   grep -qE "${RM}[[:space:]]+([^;&|]*[[:space:]])?${RMT}[[:space:]]+([^;&|]*[[:space:]])?${RMR}([[:space:];&|)]|$)" <<<"$cmd"; then
  block "'rm -r' on the repo, its parent, the root, home or .git is not allowed. Ask the user."
fi

# git switch -f / --discard-changes throws away uncommitted changes, like git checkout -f.
if grep -qE "${GIT}switch[[:space:]]+([^;&|]*[[:space:]])?(-[a-zA-Z]*f[a-zA-Z]*|--force|--discard-changes)([[:space:]]|$)" <<<"$cmd"; then
  block "'git switch -f' discards changes and is not allowed. Use 'git stash' or ask the user."
fi

# Rewriting or pruning history removes the reflog safety net.
if grep -qE "${GIT}(filter-branch|filter-repo)([[:space:]]|$)" <<<"$cmd" ||
   grep -qE "${S}([^[:space:];&|]*/)?git-filter-repo([[:space:]]|$)" <<<"$cmd" ||
   grep -qE "${GIT}gc[[:space:]]+([^;&|]*[[:space:]])?--prune" <<<"$cmd" ||
   grep -qE "${GIT}reflog[[:space:]]+(expire|delete)([[:space:]]|$)" <<<"$cmd"; then
  block "rewriting or pruning git history is not allowed. Ask the user."
fi

# 2. Commands that skip the git hooks
# Quoted text with a space in it is an argument such as a commit message, not a flag: drop it.
# Then drop the remaining quotes, since "--no-verify" is the same flag to the shell.
unquoted="$(sed -E "s/'[^']*[[:space:]][^']*'//g; s/\"[^\"]*[[:space:]][^\"]*\"//g; s/[\"'\\\\]//g" <<<"$cmd")"
hook_block() {
  block "$1 skips the git hooks and is not allowed. Fix what the hooks report instead."
}
if grep -qE "${GIT}[^;&|]*--no-verify([[:space:]]|$)" <<<"$unquoted"; then
  hook_block "--no-verify"
fi
# git commit -n is short for --no-verify (git push -n is a dry run and stays allowed).
if grep -qE "${GIT}commit[[:space:]]+([^;&|]*[[:space:]])?-[a-zA-Z]*n[a-zA-Z]*([[:space:]]|$)" <<<"$unquoted"; then
  hook_block "'git commit -n'"
fi
# LEFTHOOK=0 or LEFTHOOK=false turns lefthook off, before a command or exported.
if grep -qE '(^|[^A-Za-z0-9_])LEFTHOOK=(0|false)([^A-Za-z0-9_]|$)' <<<"$unquoted"; then
  hook_block "LEFTHOOK=0"
fi
# core.hooksPath points git at another hooks folder (git config, git -c). Keys are case-insensitive.
if grep -qiE "${S}([^[:space:];&|]*/)?git[[:space:]][^;&|]*core\.hookspath" <<<"$unquoted"; then
  hook_block "Changing core.hooksPath"
fi

# A persistent git setting can turn the hooks off or run a command on every git call
# (core.fsmonitor, alias.x=!cmd, credential helpers, filters...). Block git config writes,
# reads stay allowed, and git update-index --fsmonitor. One-off git -c only lasts one command.
if grep -qE "${GIT}update-index[[:space:]]([^;&|]*[[:space:]])?--fsmonitor([[:space:]]|$)" <<<"$cmd"; then
  hook_block "'git update-index --fsmonitor'"
fi
# git config: allow reads (--get*, --list, get/list subcommands, a single key), block writes.
while IFS= read -r seg; do
  [ -z "$seg" ] && continue
  rest="${seg#*[[:space:]]config}"
  words=()
  read -ra words <<<"$rest"
  n=0 first="" reads=0 writes=0 skip=0
  for w in ${words[@]+"${words[@]}"}; do
    if [ "$skip" -eq 1 ]; then skip=0; continue; fi
    case "$w" in
      --global | --system | --local | --worktree | --show-origin | --show-scope | --null | -z | \
      --includes | --no-includes | --name-only | --bool | --int | --path | --bool-or-int | \
      --expiry-date | --all | --regexp | --type=* | --file=* | --blob=* | --default=* | --value=* | --url=*) ;;
      --file | -f | --blob | --type | --default | --value | --url) skip=1 ;;
      --get | --get-all | --get-regexp | --get-urlmatch | --get-color | --get-colorbool | -l | --list) reads=1 ;;
      -*) writes=1 ;;
      *) n=$((n + 1)); [ "$n" -eq 1 ] && first="$w" ;;
    esac
  done
  if [ "$writes" -eq 1 ] || { [ "$reads" -eq 0 ] && [ "$n" -gt 1 ] && [ "$first" != get ] && [ "$first" != list ]; }; then
    hook_block "Changing git config"
  fi
done < <(grep -oE "${GIT}config([[:space:];&|)][^;&|]*|$)" <<<"$cmd")

# 3. Commands that touch git's own config, hooks and worktree links (any case: macOS is case-insensitive).
if grep -qiE '(^|[^A-Za-z0-9_.-])\.git/(config|hooks|info)([^A-Za-z0-9_-]|$)' <<<"$cmd" ||
   grep -qiE '(^|[^A-Za-z0-9_.-])\.git/worktrees/[^/[:space:]]+/(config|commondir|gitdir)' <<<"$cmd"; then
  block "commands that touch .git/config, .git/hooks, .git/info or worktree links are not allowed: they can turn off the git hooks. Ask the user."
fi

# 4. Commands that touch env files (templates are allowed).
# Split into words on shell punctuation, so ./.env, {.env.local,} and --env-file=.env each yield a word.
split_words() { tr -s "[:space:];&|()<>=:{},\`" '\n'; }
env_block() {
  block "commands that touch '$1' are not allowed: it holds secrets. Use .env.example to see which variables exist."
}
# Names: drop quotes and backslashes first (.e"n"v and .\env are .env to the shell).
while IFS= read -r word; do
  case "$word" in "" | *[*?[]*) continue ;; esac
  is_secret_env_name "${word##*/}" && env_block "$word"
done < <(tr -d "\\\\\"'" <<<"$cmd" | split_words)
# Globs (.en?.local, .e*): only outside quotes, where the shell expands them ('s|.*|x|' is a regex).
while IFS= read -r word; do
  case "$word" in *[*?[]*) is_secret_env_name "${word##*/}" && env_block "$word" ;; esac
done < <(sed -E "s/'[^']*'//g; s/\"[^\"]*\"//g" <<<"$cmd" | split_words)

exit 0
