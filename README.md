# Always-on Claude Code Remote Control server (Docker + systemd)

One systemd instance = one container = one project folder, all under `/srv/claude`.
The container drives the **host's** Docker daemon through the mounted socket.

## Install (on the dedicated machine, as root)

```sh
mkdir -p /srv/claude/home /srv/claude/workspace && chown -R 1000:1000 /srv/claude
docker build -t claude-rc:latest .
cp claude-rc@.service /etc/systemd/system/ && systemctl daemon-reload
systemctl enable --now claude-rc@main
docker exec -it claude-rc-main claude-rc-setup   # one time: login + trust/enable prompts
journalctl -fu claude-rc@main
```

Then pick the machine/folder in the Claude app (Code tab) or at claude.ai/code and
start sessions from your phone.

## More projects

```sh
systemctl enable --now claude-rc@myapp
docker exec -it claude-rc-myapp claude-rc-setup   # login is shared; only the trust prompt repeats
```

## Options

`/etc/claude-rc/<project>.env`, then `systemctl restart claude-rc@<project>`:

```sh
CLAUDE_RC_ARGS=--spawn worktree --permission-mode auto
```

## Wipe

```sh
systemctl stop 'claude-rc@*' && systemctl disable claude-rc@main   # repeat disable per project
rm -rf /srv/claude
docker system prune -af --volumes   # containers/images/volumes Claude created on the host daemon
```
