#!/bin/bash
# Container entrypoint: starts a rootless Docker daemon, waits for one-time
# setup, then serves Remote Control for ~/workspace/<project>.
# The container stops (and systemd restarts it) when either process exits.
set -euo pipefail

# Podman gives the capability the unit adds (CAP_SYS_ADMIN) to this non-root
# user as an ambient capability. Only the setuid newuidmap/newgidmap helpers
# need it, and they take it from the bounding set, so drop it from this whole
# process tree: with it, anything here could remount the read-only host
# configuration read-write.
if [ "$(awk '/^CapAmb:/ {print $2}' /proc/self/status)" != 0000000000000000 ]; then
  exec setpriv --inh-caps=-all --ambient-caps=-all "$0" "$@"
fi

project="${CLAUDE_RC_PROJECT:-main}"
dir="$HOME/workspace/$project"
marker="$HOME/.claude-rc/$project.ready"

mkdir -p "$dir" "$HOME/.claude-rc" "$HOME/.local/bin"
mkdir -p -m 700 "$XDG_RUNTIME_DIR"
cd "$dir"

docker_pid=""
claude_pid=""
stop() {
  # Claude first, then Docker (which stops its own containers on SIGTERM).
  for pid in "$claude_pid" "$docker_pid"; do
    [ -n "$pid" ] || continue
    kill -TERM "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  done
}
trap 'echo "[claude-rc] stopping ..."; stop; exit 0' TERM INT

# --- rootless Docker -------------------------------------------------------
# One data root per project: containers of different projects share this home,
# and two daemons must never share a data root.
echo "[claude-rc] starting rootless dockerd ..."
dockerd-rootless.sh \
  --data-root "$HOME/.local/share/docker/$project" \
  --log-level "${CLAUDE_RC_DOCKERD_LOG_LEVEL:-warn}" &
docker_pid=$!

for _ in $(seq 60); do
  docker info >/dev/null 2>&1 && break
  if ! kill -0 "$docker_pid" 2>/dev/null; then
    echo "[claude-rc] dockerd exited during startup (see the log above)" >&2
    exit 1
  fi
  sleep 1
done
if ! docker info >/dev/null 2>&1; then
  echo "[claude-rc] dockerd did not become ready within 60s" >&2
  exit 1
fi
echo "[claude-rc] docker is ready ($(docker info --format '{{.ServerVersion}}, {{.Driver}}'))"

# --- Claude Code -----------------------------------------------------------
# First boot: install Claude Code into the persistent home. It auto-updates there.
if ! command -v claude >/dev/null 2>&1; then
  echo "[claude-rc] installing Claude Code into $HOME ..."
  curl -fsSL https://claude.ai/install.sh | bash
fi

# Login and the trust / enable prompts need a terminal once. Wait here (instead
# of crash-looping) so `podman exec -it` has a running container to attach to.
until [ -f "$marker" ]; do
  echo "[claude-rc] '$project' is not set up yet. Run on the host:"
  echo "[claude-rc]   podman exec -it claude-rc-$project claude-rc-setup"
  sleep 30 &
  wait -n "$!" "$docker_pid" || true
  kill -0 "$docker_pid" 2>/dev/null || { echo "[claude-rc] dockerd exited" >&2; exit 1; }
done

export CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX="${CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX:-$project}"

echo "[claude-rc] starting: claude remote-control ${CLAUDE_RC_ARGS:-} (in $dir)"
# shellcheck disable=SC2086
# no-new-privs: nothing Claude starts can gain privileges through a setuid binary.
setpriv --no-new-privs claude remote-control ${CLAUDE_RC_ARGS:-} &
claude_pid=$!

rc=0
wait -n "$claude_pid" "$docker_pid" || rc=$?
echo "[claude-rc] a supervised process exited (status $rc); stopping the container" >&2
stop
exit "$((rc == 0 ? 1 : rc))"
