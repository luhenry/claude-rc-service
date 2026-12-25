# Always-on Claude Code Remote Control server (rootless Podman + Quadlet)

Keeps `claude remote-control` running on a dedicated machine, entirely as a
dedicated unprivileged user:

- a locked-down host user, `claude`, with no password, no login shell and no sudo;
- a **rootless Podman** container, managed by that user's **systemd user manager** through a Quadlet unit;
- a **rootless Docker daemon inside the container** for Claude to use (`docker`, `docker compose`, `docker buildx`);
- one systemd instance = one container = one project folder;
- all state in `/home/claude/claude-rc` on the host.

## Host requirements

Run these from an admin account. Each requirement has a check and, if the check
fails, a command to fix it. Package commands are for Debian/Ubuntu.

**1. Podman with Quadlet and the rootless helpers** (tested with Podman 4.9.3)

```sh
# check: prints a version and three paths
podman --version && ls /usr/lib/systemd/user-generators/podman-user-generator && command -v newuidmap slirp4netns
# install
sudo apt-get update && sudo apt-get install -y podman uidmap slirp4netns passt
```

**2. A dedicated, locked-down `claude` user**

```sh
# check: prints "ok" if the user is in no extra group, has a locked password, a private home and no login shell
u=claude; [ "$(id -Gn $u)" = "$u" ] && sudo passwd -S $u | grep -q " L " && [ "$(stat -c %a /home/$u)" = 700 ] && [ "$(getent passwd $u | cut -d: -f7)" = /usr/sbin/nologin ] && echo ok
# check: must say the user is not allowed to run sudo
sudo -l -U claude
# install
sudo useradd --create-home --shell /usr/sbin/nologin claude && sudo chmod 700 /home/claude
```

**3. A subordinate ID range of at least 65536 for that user**

```sh
# check: one line per file, third field >= 65536 (useradd normally adds these)
grep '^claude:' /etc/subuid /etc/subgid
# install: pick a range that no other line in those files overlaps
sudo usermod --add-subuids 100000-165535 --add-subgids 100000-165535 claude
```

**4. `/dev/net/tun` usable by that user**

```sh
# check: prints "ok"
sudo -u claude test -r /dev/net/tun -a -w /dev/net/tun && echo ok
# install
sudo modprobe tun && echo tun | sudo tee /etc/modules-load.d/tun.conf
```

**5. Lingering, so the user's services start at boot without a login**

```sh
# check: the file exists
ls /var/lib/systemd/linger/claude
# install
sudo loginctl enable-linger claude
```

**Optional: cap what the user can consume** (example values; pick your own)

```sh
sudo systemctl set-property user-$(id -u claude).slice MemoryMax=16G CPUQuota=400% TasksMax=8192
```

## Install

The `claude` user cannot log in, so open a shell as that user from your admin
account. Everything else in this README runs inside that shell.

```sh
sudo -u claude -H env XDG_RUNTIME_DIR=/run/user/$(id -u claude) \
  DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$(id -u claude)/bus \
  bash -c 'cd && exec bash'
```

```sh
git clone https://github.com/luhenry/claude-rc-service ~/claude-rc-service && cd ~/claude-rc-service
mkdir -p ~/claude-rc ~/.config/containers/systemd
podman build -t claude-rc:latest .

cp claude-rc@.container ~/.config/containers/systemd/
ln -s claude-rc@.container ~/.config/containers/systemd/claude-rc@main.container
systemctl --user daemon-reload
systemctl --user start claude-rc@main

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

To remove the account as well, leave that shell and run from the admin account:

```sh
sudo loginctl disable-linger claude && sudo userdel -r claude
```
