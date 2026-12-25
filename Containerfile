# Claude Code Remote Control server image, for rootless Podman.
# Runs a rootless Docker daemon inside the container for Claude to use.
# Claude Code itself is NOT baked in: the entrypoint installs it into the
# bind-mounted home on first boot, so it persists and auto-updates there.
FROM docker.io/library/ubuntu:26.04

RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl git gnupg openssh-client sudo \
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

# Non-root user, UID/GID 1000 (the Quadlet unit maps the host user onto it).
# The Ubuntu image ships an `ubuntu` user on 1000; replace it.
#
# Sub-ID ranges for rootless Docker: a rootless Podman container only has IDs
# 0-65536, so hand the nested user namespace everything except root (0) and
# claude itself (1000). That yields a full 0-65535 range inside Docker containers.
RUN (userdel -r ubuntu 2>/dev/null || true) \
    && groupadd -g 1000 claude \
    && useradd -u 1000 -g 1000 -M -d /home/claude -s /bin/bash claude \
    && install -d -o claude -g claude /home/claude \
    && printf 'claude:1:999\nclaude:1001:64536\n' > /etc/subuid \
    && cp /etc/subuid /etc/subgid \
    && echo 'claude ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/claude

COPY --chmod=0755 entrypoint.sh /usr/local/bin/claude-rc-entrypoint
COPY --chmod=0755 setup.sh      /usr/local/bin/claude-rc-setup

USER claude
ENV HOME=/home/claude \
    PATH=/home/claude/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    XDG_RUNTIME_DIR=/tmp/claude-runtime \
    DOCKER_HOST=unix:///tmp/claude-runtime/docker.sock
WORKDIR /home/claude
ENTRYPOINT ["claude-rc-entrypoint"]
