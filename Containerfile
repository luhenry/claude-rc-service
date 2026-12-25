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

# Run as the image's stock `ubuntu` user, UID/GID 1000 (the Quadlet unit maps
# the host user onto it).
#
# Sub-ID ranges for rootless Docker: a rootless Podman container only has IDs
# 0-65536, so hand the nested user namespace everything except root (0) and
# ubuntu itself (1000). That yields a full 0-65535 range inside Docker containers.
RUN printf 'ubuntu:1:999\nubuntu:1001:64536\n' > /etc/subuid \
    && cp /etc/subuid /etc/subgid \
    && echo 'ubuntu ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/ubuntu

COPY --chmod=0755 entrypoint.sh /usr/local/bin/claude-rc-entrypoint
COPY --chmod=0755 setup.sh      /usr/local/bin/claude-rc-setup

USER ubuntu
ENV HOME=/home/ubuntu \
    PATH=/home/ubuntu/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    XDG_RUNTIME_DIR=/tmp/claude-runtime \
    DOCKER_HOST=unix:///tmp/claude-runtime/docker.sock
WORKDIR /home/ubuntu
ENTRYPOINT ["claude-rc-entrypoint"]
