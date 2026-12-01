FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive
ENV LANG=en_US.UTF-8
ENV LC_ALL=en_US.UTF-8

# Base CLIs already present on Cursor/Codex Cloud images; kept out of install.sh
# so curl|bash overlays do not reinstall them.
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    git \
    jq \
    locales \
    python3 \
    ripgrep \
    sudo \
    tmux \
    unzip \
    xz-utils \
    && locale-gen en_US.UTF-8 \
    && update-locale LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 \
    && rm -rf /var/lib/apt/lists/*

COPY install.sh /tmp/install.sh
RUN AGENT_USER=ubuntu bash /tmp/install.sh && rm -f /tmp/install.sh

USER ubuntu
WORKDIR /home/ubuntu
