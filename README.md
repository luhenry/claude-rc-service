# Always-on Claude Code Remote Control server (rootless Podman + Quadlet)

Keeps `claude remote-control` running on a dedicated machine, entirely as an
unprivileged user:

- a **rootless Podman** container, managed by the **systemd user manager** through a Quadlet unit;
- a **rootless Docker daemon inside the container** for Claude to use (`docker`, `docker compose`, `docker buildx`);
- one systemd instance = one container = one project folder;
- all state in `~/claude-rc` on the host, owned by your user.

Nothing here needs root on the host except enabling lingering once.

## Host requirements

- Podman with Quadlet and template-unit support (tested with Podman 4.9.3).
- A subordinate ID range of at least 65536 for your user in `/etc/subuid` and `/etc/subgid`.
- `/dev/net/tun` usable by your user (the default on most distributions).

## Install (as your normal user)

```sh
mkdir -p ~/claude-rc ~/.config/containers/systemd
podman build -t claude-rc:latest .

cp claude-rc@.container ~/.config/containers/systemd/
ln -s claude-rc@.container ~/.config/containers/systemd/claude-rc@main.container
systemctl --user daemon-reload
systemctl --user start claude-rc@main

sudo loginctl enable-linger "$USER"   # start at boot and keep running after logout

podman exec -it claude-rc-main claude-rc-setup   # one time: login + trust/enable prompts
journalctl --user -fu claude-rc@main
```

The symlink is what creates (and enables) the `main` instance; Quadlet units are
generated, so there is no `systemctl enable` step.

Then pick the machine/folder in the Claude app (Code tab) or at claude.ai/code and
start sessions from your phone.

## More projects

```sh
ln -s claude-rc@.container ~/.config/containers/systemd/claude-rc@myapp.container
systemctl --user daemon-reload
systemctl --user start claude-rc@myapp
podman exec -it claude-rc-myapp claude-rc-setup   # login is shared; only the trust prompt repeats
```

Each project gets its own container, its own folder (`~/claude-rc/workspace/<project>`)
and its own Docker daemon and image store (`~/claude-rc/.local/share/docker/<project>`).

## Options

`~/.config/claude-rc/<project>.env`, then `systemctl --user restart claude-rc@<project>`:

```sh
CLAUDE_RC_ARGS=--spawn worktree --permission-mode auto
```

## Docker inside the container

- Ports that Claude publishes (`docker run -p 3000:3000 ...`) are reachable on
  `localhost` inside the Claude container. To reach one from another device, add
  `PublishPort=3000:3000` to the unit.
- The daemon runs without cgroup resource limits (`--memory`, `--cpus` are ignored).
- Tools installed with `apt` inside the container are lost on restart; add
  durable ones to the `Containerfile` and rebuild.

## Update

```sh
podman build -t claude-rc:latest .
systemctl --user restart 'claude-rc@*'
```

Claude Code itself lives in `~/claude-rc` and updates itself.

## Wipe

```sh
systemctl --user stop 'claude-rc@*'
rm ~/.config/containers/systemd/claude-rc@*.container && systemctl --user daemon-reload
podman unshare rm -rf ~/claude-rc     # plain rm cannot remove Docker's sub-UID-owned layers
podman rmi claude-rc:latest
```
