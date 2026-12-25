# Claude Code Remote Control server image, for rootless Podman.
# Runs a rootless Docker daemon inside the container for Claude to use.
# Claude Code itself is NOT baked in: the entrypoint installs it into the
# bind-mounted home on first boot, so it persists and auto-updates there.
FROM docker.io/library/ubuntu:26.04

RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl git gh gnupg openssh-client sudo \
      ripgrep jq less procps unzip build-essential \
      uidmap slirp4netns iptables iproute2 kmod \
    && rm -rf /var/lib/apt/lists/*

# Docker engine, CLI plugins and the rootless helpers (rootlesskit, dockerd-rootless.sh).
RUN install -m 0755 -d /etc/apt/keyrings \
    && curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc \
    && . /etc/os-release \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu ${UBUNTU_CODENAME} stable" \
       > /etc/apt/sources.list.d/docker.list \
    && apt-get update && apt-get install -y --no-install-recommends \
       docker-ce docker-ce-cli containerd.io docker-ce-rootless-extras \
       docker-buildx-plugin docker-compose-plugin \
    && rm -rf /var/lib/apt/lists/*

# Run as the image's stock `ubuntu` user, UID/GID 1000 (the Quadlet unit maps
# the host user onto it).
#
# Sub-ID ranges for rootless Docker: a rootless Podman container only has IDs
# 0-65536, so hand the nested user namespace everything except root (0) and
# ubuntu itself (1000). That yields a full 0-65535 range inside Docker containers.
#
# Passwordless sudo is a convenience for Claude (apt install and the like). The
# container holds CAP_SYS_ADMIN for the nested Docker daemon, so root inside it
# can remount the read-only host configuration read-write: the read-only mounts
# guard against accidents, not against a process that deliberately uses sudo.
RUN printf 'ubuntu:1:999\nubuntu:1001:64536\n' > /etc/subuid \
    && cp /etc/subuid /etc/subgid \
    && echo 'ubuntu ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/ubuntu

# Host-provided configuration. The Quadlet unit mounts the host user's git, gh
# and SSH configuration read-only under /etc/claude-rc, and the host's SSH agent
# socket under /run/claude-rc. Wire them in at system level so the container's
# own (writable) ~/.gitconfig and ~/.ssh still work and take precedence.
#
# All git access to GitHub goes over HTTPS with the gh token: gh is the
# credential helper, and SSH-style GitHub URLs are rewritten to HTTPS.
RUN mkdir -p /etc/claude-rc/git /etc/claude-rc/gh /etc/claude-rc/ssh \
    && git config --system include.path /etc/claude-rc/git/config \
    && git config --system credential.https://github.com.helper '' \
    && git config --system --add credential.https://github.com.helper '!gh auth git-credential' \
    && git config --system credential.https://gist.github.com.helper '' \
    && git config --system --add credential.https://gist.github.com.helper '!gh auth git-credential' \
    && git config --system url.https://github.com/.insteadOf git@github.com: \
    && git config --system --add url.https://github.com/.insteadOf ssh://git@github.com/ \
    && git config --system --add url.https://github.com/.insteadOf git://github.com/ \
    && git config --system url.https://gist.github.com/.insteadOf git@gist.github.com: \
    && git config --system --add url.https://gist.github.com/.insteadOf ssh://git@gist.github.com/ \
    && printf '%s\n' \
       'GlobalKnownHostsFile /etc/ssh/ssh_known_hosts /etc/ssh/ssh_known_hosts2 /etc/claude-rc/ssh/known_hosts' \
       'Include /etc/claude-rc/ssh/config' \
       > /etc/ssh/ssh_config.d/50-claude-rc.conf

COPY --chmod=0755 entrypoint.sh /usr/local/bin/claude-rc-entrypoint
COPY --chmod=0755 setup.sh      /usr/local/bin/claude-rc-setup

USER ubuntu
ENV HOME=/home/ubuntu \
    PATH=/home/ubuntu/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    XDG_RUNTIME_DIR=/tmp/claude-runtime \
    DOCKER_HOST=unix:///tmp/claude-runtime/docker.sock \
    GH_CONFIG_DIR=/etc/claude-rc/gh \
    SSH_AUTH_SOCK=/run/claude-rc/ssh-agent.sock
WORKDIR /home/ubuntu
ENTRYPOINT ["claude-rc-entrypoint"]
