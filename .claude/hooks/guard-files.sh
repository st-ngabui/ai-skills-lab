#!/usr/bin/env bash
# PreToolUse guard for the Read and Grep tools.
# Blocks reading .env files (any case, or a glob for one), except templates.
# Exit 0 = allow, exit 2 = block (stderr is shown to the agent).
set -uo pipefail

# Without jq the input can't be read: block every read instead of letting them all through.
command -v jq >/dev/null 2>&1 || {
  echo "Blocked by .claude/hooks/guard-files.sh: jq is not installed, so this read can't be checked. Ask the user to install it: brew install jq" >&2
  exit 2
}

. "$(dirname "$0")/env-names.sh"

input="$(cat)"
paths="$(jq -r '.tool_input | (.file_path, .path, .glob) // empty' <<<"$input")"

while IFS= read -r p; do
  [ -z "$p" ] && continue
  if is_secret_env_name "$(basename -- "$p")"; then
    echo "Blocked by .claude/hooks/guard-files.sh: '$p' holds secrets and cannot be read by the agent. Use .env.example to see which variables exist." >&2
    exit 2
  fi
done <<<"$paths"

exit 0
