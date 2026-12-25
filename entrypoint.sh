#!/bin/bash
# Runs as PID 1's child (docker --init). Waits for one-time setup, then serves
# Remote Control for /srv/claude/workspace/<project> in the foreground.
set -euo pipefail

project="${CLAUDE_RC_PROJECT:-main}"
dir="/srv/claude/workspace/$project"
marker="$HOME/.claude-rc/$project.ready"

mkdir -p "$dir" "$HOME/.claude-rc" "$HOME/.local/bin"
cd "$dir"

# First boot: install Claude Code into the persistent home. It auto-updates there.
if ! command -v claude >/dev/null 2>&1; then
  echo "[claude-rc] installing Claude Code into $HOME ..."
  curl -fsSL https://claude.ai/install.sh | bash
fi

# Login and the trust / enable prompts need a terminal once. Wait here (instead
# of crash-looping) so `docker exec -it` has a running container to attach to.
until [ -f "$marker" ]; do
  echo "[claude-rc] '$project' is not set up yet. Run on the host:"
  echo "[claude-rc]   docker exec -it claude-rc-$project claude-rc-setup"
  sleep 30
done

export CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX="${CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX:-$project}"

echo "[claude-rc] starting: claude remote-control ${CLAUDE_RC_ARGS:-} (in $dir)"
# shellcheck disable=SC2086
exec claude remote-control ${CLAUDE_RC_ARGS:-}
