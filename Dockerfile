# Claude Code Remote Control server image.
# Claude Code itself is NOT baked in: the entrypoint installs it into the
# bind-mounted home on first boot, so it persists and auto-updates there.
FROM debian:bookworm-slim

ARG UID=1000
ARG GID=1000

RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl git gnupg openssh-client sudo \
      ripgrep jq less procps unzip build-essential \
    && rm -rf /var/lib/apt/lists/*

# Docker CLI only (no daemon): it talks to the host daemon through the mounted socket.
RUN install -m 0755 -d /etc/apt/keyrings \
    && curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian bookworm stable" \
       > /etc/apt/sources.list.d/docker.list \
    && apt-get update && apt-get install -y --no-install-recommends \
       docker-ce-cli docker-buildx-plugin docker-compose-plugin \
    && rm -rf /var/lib/apt/lists/*

# Non-root user (bypassPermissions refuses to run as root). Its home lives on
# the bind mount at the SAME path as on the host, so that `docker run -v $PWD:...`
# issued from inside this container resolves correctly on the host daemon.
RUN groupadd -g ${GID} claude \
    && useradd -u ${UID} -g ${GID} -M -d /srv/claude/home -s /bin/bash claude \
    && echo 'claude ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/claude

COPY --chmod=0755 entrypoint.sh /usr/local/bin/claude-rc-entrypoint
COPY --chmod=0755 setup.sh      /usr/local/bin/claude-rc-setup

USER claude
ENV HOME=/srv/claude/home \
    PATH=/srv/claude/home/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
WORKDIR /srv/claude/workspace
ENTRYPOINT ["claude-rc-entrypoint"]
