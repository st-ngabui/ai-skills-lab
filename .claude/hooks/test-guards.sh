#!/usr/bin/env bash
# Tests for the PreToolUse guards. Run: bash .claude/hooks/test-guards.sh
set -uo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
pass=0
fail=0

check() { # check <script> <expected allow|block> <tool> <json tool_input>
  local script="$1" expected="$2" tool="$3" tool_input="$4" code actual
  jq -n --arg tool "$tool" --argjson ti "$tool_input" \
    '{hook_event_name: "PreToolUse", tool_name: $tool, tool_input: $ti}' |
    "$dir/$script" >/dev/null 2>&1
  code=$?
  case "$code" in 0) actual=allow ;; 2) actual=block ;; *) actual="error($code)" ;; esac
  if [ "$actual" = "$expected" ]; then
    pass=$((pass + 1)); printf '  ok    %-5s %s\n' "$expected" "$tool_input"
  else
    fail=$((fail + 1)); printf '  FAIL  expected %s, got %s: %s\n' "$expected" "$actual" "$tool_input"
  fi
}

bash_case() { check guard-bash.sh "$1" Bash "$(jq -cn --arg c "$2" '{command: $c}')"; }

echo "guard-bash.sh: destructive commands"
bash_case block 'rm -rf node_modules'
bash_case block 'rm -fr dist'
bash_case block 'rm -r -f build'
bash_case block 'rm --recursive --force out'
bash_case block 'sudo rm -rf /'
bash_case block 'ls && rm -rf .next'
bash_case block 'git push --force origin main'
bash_case block 'git push origin main --force'
bash_case block 'git push -f'
bash_case block 'git push -uf origin main'
bash_case allow 'git push origin feature-f'
bash_case block 'git push --force-with-lease'
bash_case block 'git push origin +main'
bash_case block 'git reset --hard HEAD~1'
bash_case block 'for d in a b; do rm -rf "$d"; done'
bash_case block 'if [ -d out ]; then rm -rf out; fi'
bash_case block 'find . -name x | xargs rm -rf'
bash_case block 'find . -name x -print0 | xargs -0 rm -rf'
bash_case block 'find . -name node_modules -exec rm -rf {} +'
bash_case block '/bin/rm -rf build'
bash_case block '\rm -rf build'
bash_case block 'env rm -rf build'
bash_case block 'FOO=1 rm -rf build'
bash_case block 'git -C ../other push --force'
bash_case block 'git -c push.default=current push -f'
bash_case block 'git --no-pager push origin +main'
bash_case block 'git -C ../other reset --hard'
bash_case block '/usr/bin/git reset --hard'
bash_case allow 'git -C ../other push origin feature/coupon'
bash_case allow 'git -C ../other status'
bash_case allow 'git log --oneline -- push'
bash_case allow "$(printf 'cat > msg.txt <<EOF\n- rm -rf is now blocked\n- git push --force too\nEOF')"
bash_case allow 'rm app/old-page.tsx'
bash_case allow 'rm app/l2-demo-format.ts app/re-fetch.ts'
bash_case allow 'rm -r app/old-dir'
bash_case allow 'echo "never run rm -rf"'
bash_case allow 'git push -u origin feature/coupon'
bash_case allow 'git reset --soft HEAD~1'
bash_case allow 'git commit -m "fix: coupon"'
bash_case allow 'pnpm build'
bash_case block 'git clean -fd'
bash_case block 'git clean -xdf'
bash_case block 'git clean --force'
bash_case block 'git -C ../other clean -f'
bash_case allow 'git clean -n'
bash_case allow 'git clean --dry-run -d'
bash_case block 'git checkout .'
bash_case block 'git checkout -- .'
bash_case block 'git checkout -f main'
bash_case block 'git checkout --force feature'
bash_case allow 'git checkout -b feature-f'
bash_case allow 'git checkout main'
bash_case allow 'git checkout main -- app/page.tsx'
bash_case allow 'git checkout ../other'
bash_case block 'git restore .'
bash_case block 'git restore :/'
bash_case block 'git restore --staged --worktree .'
bash_case allow 'git restore --staged .'
bash_case allow 'git restore app/page.tsx'
bash_case block 'git stash clear'
bash_case block 'git stash drop'
bash_case block 'git stash drop stash@{1}'
bash_case allow 'git stash'
bash_case allow 'git stash pop'
bash_case allow 'git stash list'
bash_case block 'git branch -D feature'
bash_case block 'git branch --delete --force feature'
bash_case block 'git branch -df feature'
bash_case allow 'git branch -d feature'
bash_case allow 'git branch -a'
bash_case block 'git update-ref -d refs/heads/feature'
bash_case block 'git -C ../other update-ref -d refs/heads/x'
bash_case allow 'git update-ref refs/heads/x HEAD'
bash_case block 'find . -name "*.log" -delete'
bash_case block 'cd out && find . -type f -delete'
bash_case allow 'find . -name "*.log"'
bash_case allow 'git commit -m "block git clean -fd and find -delete"'
bash_case block 'rm -r .git'
bash_case block 'rm -R .'
bash_case block 'rm -r ..'
bash_case block 'rm -r ~'
bash_case block 'rm -r $HOME'
bash_case block 'rm -r /'
bash_case block 'rm -r *'
bash_case block 'rm .git -r'
bash_case block 'cd /tmp && rm -r ./*'
bash_case allow 'rm -r app/old-dir'
bash_case allow 'rm -r .github/old'
bash_case allow 'rm -r ./dist'
bash_case allow 'rm .gitkeep'
bash_case block 'git switch -f main'
bash_case block 'git switch --discard-changes main'
bash_case allow 'git switch -c feature-f'
bash_case allow 'git switch main'
bash_case block 'git filter-branch --tree-filter x HEAD'
bash_case block 'git filter-repo --path secrets.txt --invert-paths'
bash_case block 'git-filter-repo --path x'
bash_case block 'git gc --prune=now'
bash_case block 'git reflog expire --expire=now --all'
bash_case block 'git reflog delete HEAD@{1}'
bash_case allow 'git gc'
bash_case allow 'git reflog'
bash_case allow 'git reflog show main'

echo "guard-bash.sh: skipping git hooks"
bash_case block 'git commit --no-verify -m x'
bash_case block 'git commit -m "fix: coupon" --no-verify'
bash_case block 'git push --no-verify'
bash_case block 'git push origin main "--no-verify"'
bash_case block 'sudo git commit --no-verify'
bash_case block 'git -C ../other push --no-verify'
bash_case block '/usr/bin/git merge --no-verify feature'
bash_case block 'git add . && git commit --no-verify -m x'
bash_case block 'git commit -n -m x'
bash_case block 'git commit -anm x'
bash_case block 'git commit -m x -n'
bash_case block 'LEFTHOOK=0 git commit -m x'
bash_case block 'LEFTHOOK=false git push'
bash_case block 'export LEFTHOOK=0'
bash_case block 'env LEFTHOOK=0 git commit -m x'
bash_case block 'git config core.hooksPath /dev/null'
bash_case block 'git config --local core.hooksPath .nohooks'
bash_case block 'git -c core.hooksPath=/dev/null commit -m x'
bash_case block 'git config core.hookspath x'
bash_case allow 'git push -n'
bash_case allow 'git push --dry-run origin main'
bash_case allow 'git commit -m "say why we never use --no-verify"'
bash_case allow "git commit -m 'LEFTHOOK=0 is blocked now'"
bash_case allow 'git commit --no-edit'
bash_case allow 'git commit -am "fix: coupon"'
bash_case allow 'grep -n no-verify CLAUDE.md'
bash_case allow 'echo $LEFTHOOK'
bash_case allow 'LEFTHOOK_VERBOSE=1 git commit -m x'
bash_case allow 'pnpm exec lefthook run pre-commit'
bash_case block 'git config core.fsmonitor "touch x"'
bash_case block 'git config alias.st "!rm -rf x"'
bash_case block 'git config --global user.email a@b.c'
bash_case block 'git config user.name "A B"'
bash_case block 'git config --unset core.hooksPath'
bash_case block 'git config --add credential.helper store'
bash_case block 'git config set user.name x'
bash_case block 'git -C ../other config core.fsmonitor x'
bash_case block 'git config -e'
bash_case block 'git update-index --fsmonitor'
bash_case allow 'git config user.name'
bash_case allow 'git config --get remote.origin.url'
bash_case allow 'git config --global --get user.email'
bash_case allow 'git config --list'
bash_case allow 'git config -l --show-origin'
bash_case allow 'git config get user.name'
bash_case allow 'git config --get-regexp ^alias'
bash_case allow 'git -c core.editor=true rebase --continue'
bash_case allow 'git update-index --no-fsmonitor'

echo "guard-bash.sh: git config files, hooks and worktree links"
bash_case block 'cat .git/config'
bash_case block 'echo "[core]" >> .git/config'
bash_case block 'cp pre-commit .git/hooks/pre-commit'
bash_case block 'chmod -x .git/hooks/pre-push'
bash_case block 'ls .git/hooks'
bash_case block 'echo "*.ts -diff" > .git/info/attributes'
bash_case block 'sed -i "" "s/x/y/" ../repo/.git/worktrees/feat/gitdir'
bash_case block 'cat .GIT/HOOKS/pre-commit'
bash_case allow 'cat .git/HEAD'
bash_case allow 'git log --oneline'
bash_case allow 'ls .github/workflows'
bash_case allow 'cat .gitignore'
bash_case allow 'cat my-repo.git/config.example'
bash_case allow 'pnpm exec lefthook install'
bash_case allow 'git -C config-dir status'
bash_case allow 'git config'
bash_case allow 'git config --list; git status'
bash_case block 'git status; git config core.fsmonitor x'
bash_case allow 'git commit -m "docs: rm -r . and git config writes are blocked"'

echo "guard-bash.sh: env files"
bash_case block 'cat .env'
bash_case block 'cat .env.local'
bash_case block 'cat .env.staging'
bash_case block 'source .env.local && pnpm dev'
bash_case block 'grep STRIPE .env.local'
bash_case block 'echo FOO=1 >> .env'
bash_case block 'cp ./.env.local /tmp/x'
bash_case block 'git add .env.production'
bash_case block 'cat .ENV.local'
bash_case block 'cat .Env'
bash_case block 'cat .en?.local'
bash_case block 'cat .env*'
bash_case block 'cat {.env.local,}'
bash_case block 'cat .e"n"v'
bash_case block 'cat .\env.local'
bash_case block 'node --env-file=.env.local server.js'
bash_case allow 'cat .env.example'
bash_case allow 'grep -rn "process.env" app'
bash_case allow 'ls -la'
bash_case allow 'direnv allow .envrc'
bash_case allow 'cat .env-cmdrc'
bash_case allow 'ls docs/.environment'
bash_case allow 'grep -E "a.*b" app/page.tsx'
bash_case allow 'sed -n "s/.*//p" app/page.tsx'
bash_case allow "sed -i '' '1s|.*|#!/bin/bash|' x.sh"
bash_case block 'cat .*'

file_case() { check guard-files.sh "$1" "$2" "$3"; }

echo "guard-files.sh"
file_case block Read '{"file_path": "/repo/.env"}'
file_case block Read '{"file_path": "/repo/.env.local"}'
file_case block Grep '{"pattern": "KEY", "path": "/repo/.env.local"}'
file_case block Grep '{"pattern": "KEY", "glob": ".env*"}'
file_case block Read '{"file_path": "/repo/.ENV.local"}'
file_case block Read '{"file_path": "/repo/.Env"}'
file_case block Grep '{"pattern": "KEY", "glob": ".en?.local"}'
file_case allow Read '{"file_path": "/repo/.envrc"}'
file_case allow Read '{"file_path": "/repo/.env.example"}'
file_case allow Read '{"file_path": "/repo/app/page.tsx"}'
file_case allow Grep '{"pattern": "env", "path": "/repo/app", "glob": "*.tsx"}'

echo "missing jq: both guards block"
# PATH with no jq in it (and nothing else): the guards must block, not allow.
for script in guard-bash.sh guard-files.sh; do
  PATH=/nonexistent "$BASH" "$dir/$script" <<<'{"tool_input": {"command": "ls", "file_path": "/repo/app/page.tsx"}}' >/dev/null 2>&1
  code=$?
  if [ "$code" -eq 2 ]; then
    pass=$((pass + 1)); printf '  ok    block %s without jq\n' "$script"
  else
    fail=$((fail + 1)); printf '  FAIL  expected block, got exit %s: %s without jq\n' "$code" "$script"
  fi
done

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
