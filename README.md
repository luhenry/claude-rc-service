# Always-on Claude Code Remote Control server (rootless Podman + Quadlet)

Keeps `claude remote-control` running on a dedicated machine, entirely as a
dedicated unprivileged user:

- a locked-down host user, `claude`, with no password, no login shell and no sudo;
- a **rootless Podman** container, managed by that user's **systemd user manager** through a Quadlet unit;
- a **rootless Docker daemon inside the container** for Claude to use (`docker`, `docker compose`, `docker buildx`);
- one systemd instance = one container = one project folder;
- all state in `/home/claude/claude-rc` on the host;
- git, gh and SSH configuration set once on the host user and shared **read-only** with every container; SSH keys stay on the host, behind an SSH agent.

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

**6. git, gh and the OpenSSH client**, to set up the credentials that are shared with the containers

```sh
# check: prints four paths
command -v git gh ssh-agent ssh-add
# install
sudo apt-get install -y git gh openssh-client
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

mkdir -p ~/.config/systemd/user && cp claude-rc-ssh-agent.service ~/.config/systemd/user/
cp claude-rc@.container ~/.config/containers/systemd/
ln -s claude-rc@.container ~/.config/containers/systemd/claude-rc@main.container
systemctl --user daemon-reload
systemctl --user enable --now claude-rc-ssh-agent
systemctl --user start claude-rc@main

podman exec -it claude-rc-main claude-rc-setup   # one time: login + trust/enable prompts
journalctl --user -fu claude-rc@main
```

The symlink is what creates (and enables) the `main` instance; Quadlet units are
generated, so there is no `systemctl enable` step.

Then pick the machine/folder in the Claude app (Code tab) or at claude.ai/code and
start sessions from your phone.

## Credentials: git, gh and SSH

You configure these once, as the host `claude` user. Every container sees them
read-only, so nothing running inside a container can change them.

| On the host | In the container | Used by |
| --- | --- | --- |
| `~/.config/git/` | `/etc/claude-rc/git/` | git (included from the system git config) |
| `~/.config/gh/` | `/etc/claude-rc/gh/` | gh (`GH_CONFIG_DIR`), and git over HTTPS to GitHub |
| `~/.ssh/config` | `/etc/claude-rc/ssh/config` | ssh (included from the system SSH config) |
| `~/.ssh/known_hosts` | `/etc/claude-rc/ssh/known_hosts` | ssh (as a global known-hosts file) |
| SSH agent socket | `/run/claude-rc/ssh-agent.sock` | ssh (`SSH_AUTH_SOCK`) |

The unit creates any of these that are missing when it starts.

**git.** Keep the configuration in `~/.config/git/config`, not `~/.gitconfig`.
`git config --global` writes there as long as that file exists and `~/.gitconfig`
does not:

```sh
mkdir -p ~/.config/git && touch ~/.config/git/config
git config --global user.name  "Your Name"
git config --global user.email "you@example.com"
```

**gh.** Log in on the host and keep the token in gh's own configuration file, where
the containers can read it:

```sh
gh auth login --insecure-storage
```

Inside the containers, all git access to GitHub uses this token: gh is git's
credential helper for `https://github.com`, and SSH-style GitHub URLs
(`git@github.com:owner/repo`, `ssh://git@github.com/...`) are rewritten to HTTPS
with `url.<base>.insteadOf` in the image's system git config. There is no
`gh auth setup-git` step, and no SSH key is needed for GitHub.

Gists work the same way: `gh gist create`, `gh gist list` and `gh gist clone` use
this token, and so does git access to `gist.github.com`. The token needs the
`gist` scope, which `gh auth login` requests by default; a token you paste in
must include it.

The token is readable inside the containers; prefer a fine-grained token limited
to the repositories Claude works on
(`gh auth login --insecure-storage --with-token < token.txt`).

**SSH.** For hosts other than GitHub. Private keys are never mounted. They stay in the host's `~/.ssh`, and
`claude-rc-ssh-agent.service` runs an agent that holds them; the containers get
only the agent's socket. A container can ask the agent to sign with a key but
cannot read the key.

```sh
ssh-keygen -t ed25519 -N '' -f ~/.ssh/id_ed25519      # then register the .pub where needed
ssh-keyscan git.example.com >> ~/.ssh/known_hosts
systemctl --user restart claude-rc-ssh-agent           # loads ~/.ssh/id_* that have no passphrase
podman exec claude-rc-main ssh-add -l                  # lists the key from inside the container
```

- A key with a passphrase has to be loaded by hand after each boot:
  `SSH_AUTH_SOCK=$XDG_RUNTIME_DIR/claude-rc/ssh-agent.sock ssh-add ~/.ssh/<key>`.
- While the agent holds a key, anything in a container can authenticate with it.
  Use a dedicated key, and consider limiting where it may be used
  (`ssh-add -h git.example.com ~/.ssh/<key>`) or for how long (`ssh-add -t 8h ...`).
- `~/.ssh/config` and `~/.ssh/known_hosts` are mounted as single files. If a tool
  replaces one of them instead of editing it in place (most editors, and
  `ssh-keygen -R`), restart the containers to pick up the new file. The git and
  gh folders are live.
- `IdentityFile` lines in `~/.ssh/config` point at files that do not exist in the
  container. Point them at the `.pub` file and copy that file into
  `~/claude-rc/.ssh/`, or leave them out and let the agent offer its keys.

Inside a container, `~/.gitconfig` and `~/.ssh/` are still writable and private to
the containers; settings there are applied on top of the host's.

**How far read-only goes.** The read-only mounts protect the host's
configuration from ordinary processes in a container, and from Docker
containers that Claude starts. They do not hold against root inside the
container: the container has `CAP_SYS_ADMIN`, which the nested Docker daemon
needs, and that capability is enough to remount a read-only folder read-write.
The service itself runs without the capability, but Claude has passwordless
`sudo`, so a process that deliberately uses it can change these host files. To
close that, remove `sudo` from the `Containerfile`.

The gh configuration must be in the format gh has used since version 2.40
(`gh --version` on the host), because the containers cannot migrate an older one.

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
- Claude has passwordless `sudo` inside the container. Tools installed with `apt`
  are lost on restart; add durable ones to the `Containerfile` and rebuild.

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
