#!/bin/bash
# One-time interactive setup for a project. Run with:
#   podman exec -it claude-rc-<project> claude-rc-setup
set -uo pipefail

# Run without the container's added capability and without a way to gain
# privileges, like the service does (see the entrypoint).
if [ "$(awk '/^NoNewPrivs:/ {print $2}' /proc/self/status)" != 1 ]; then
  exec setpriv --inh-caps=-all --ambient-caps=-all --no-new-privs "$0" "$@"
fi

project="${CLAUDE_RC_PROJECT:-main}"
dir="$HOME/workspace/$project"
marker="$HOME/.claude-rc/$project.ready"
cd "$dir" || exit 1

if ! claude auth status >/dev/null 2>&1; then
  echo "== Step 1: log in with your claude.ai subscription (open the URL on any device, paste the code back) =="
  claude auth login || exit 1
fi

cat <<MSG

== Step 2: first interactive run in $dir ==
Answer the "Trust this folder?" and "Enable Remote Control?" prompts.
Once it shows a session URL / says it is connected, press Ctrl-C to hand over to the service.

MSG
claude remote-control

echo
read -r -p "Did Remote Control connect successfully? [y/N] " ok
if [[ "$ok" =~ ^[Yy] ]]; then
  mkdir -p "$(dirname "$marker")" && touch "$marker"
  echo "Done. The service picks this up within 30 seconds (journalctl --user -fu claude-rc@$project)."
else
  echo "Not marked ready. Fix the problem and run claude-rc-setup again."
  exit 1
fi
