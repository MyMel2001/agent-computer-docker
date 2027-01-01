# syntax=docker/dockerfile:1.7
FROM ubuntu:26.04

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    SHELL=/bin/bash \
    PATH="/home/bot/.local/bin:/usr/local/bin:${PATH}" \
    AGENT_WORKSPACE=/workspace \
    AGENT_DISPLAY_BASE=10

# Core OS, X11, GNOME desktop, noVNC/websockify, SSH, and developer tooling
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    wget \
    git \
    jq \
    ripgrep \
    fd-find \
    tmux \
    htop \
    unzip \
    zip \
    openssh-server \
    sudo \
    supervisor \
    dbus-x11 \
    x11vnc \
    xvfb \
    xdotool \
    wmctrl \
    scrot \
    novnc \
    websockify \
    gnome-session \
    gnome-terminal \
    ubuntu-desktop-minimal \
    fonts-noto-color-emoji \
    build-essential \
    python3 \
    python3-pip \
    python3-venv \
    xfsprogs \
    && rm -rf /var/lib/apt/lists/*

# Optional Node.js LTS + Python helpers for browser/CLI agent workflows
RUN curl -fsSL https://deb.nodesource.com/setup_lts.x | bash - \
    && apt-get update && apt-get install -y --no-install-recommends nodejs \
    && rm -rf /var/lib/apt/lists/*

# Create the 'bot' user with Bash shell, SSH password 'pa$5wd', and passwordless sudo
RUN useradd -m -s /bin/bash -G sudo,adm bot \
    && echo "bot:pa\$5wd" | chpasswd \
    && echo "bot ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/90-bot-nopasswd \
    && chmod 0440 /etc/sudoers.d/90-bot-nopasswd

# Configure SSHD on port 7374 with password auth enabled for 'bot'
RUN mkdir -p /var/run/sshd /etc/ssh/sshd_config.d \
    && printf '%s\n' \
        'Port 7374' \
        'PasswordAuthentication yes' \
        'PubkeyAuthentication yes' \
        'PermitRootLogin no' \
        'X11Forwarding yes' \
        'AllowTcpForwarding yes' \
        'ClientAliveInterval 30' \
        'ClientAliveCountMax 6' \
        > /etc/ssh/sshd_config.d/agent.conf

# Allow unprivileged user namespaces / Electron & Chromium sandboxes in containerised Ubuntu
RUN printf '%s\n' \
        'kernel.apparmor_restrict_unprivileged_userns = 0' \
        'fs.inotify.max_user_watches = 1048576' \
        'fs.inotify.max_user_instances = 1024' \
        'fs.inotify.max_queued_events = 65536' \
        'vm.max_map_count = 262144' \
        > /etc/sysctl.d/99-agent-computer.conf

# Ensure noVNC serves index.html at root
RUN ln -sf /usr/share/novnc/vnc.html /usr/share/novnc/index.html

# Helper to start a private X11 + GNOME + x11vnc + noVNC session on demand
COPY --chmod=0755 <<'EOF' /usr/local/bin/agent-session
#!/usr/bin/env bash
set -euo pipefail

SESSION="${1:-default}"
RES="${2:-1920x1080x24}"
STATE_DIR="/run/agent-sessions/${SESSION}"
mkdir -p "${STATE_DIR}"

# Deterministic display number per session name (avoids collisions across agents)
HASH_NUM="$(printf '%s' "${SESSION}" | cksum | awk '{print ($1 % 80) + 10}')"
DISPLAY_NUM=":${HASH_NUM}"
VNC_PORT="$((5900 + HASH_NUM))"
NOVNC_PORT="$((6080 + HASH_NUM))"

export DISPLAY="${DISPLAY_NUM}"
export XDG_RUNTIME_DIR="${STATE_DIR}/xdg"
mkdir -p "${XDG_RUNTIME_DIR}"
chmod 700 "${XDG_RUNTIME_DIR}"

if [ -e "/tmp/.X${HASH_NUM}-lock" ]; then
  echo "Session ${SESSION} already active on ${DISPLAY_NUM} (VNC ${VNC_PORT}, noVNC ${NOVNC_PORT})"
  exit 0
fi

Xvfb "${DISPLAY_NUM}" -screen 0 "${RES}" -ac +extension RANDR >"${STATE_DIR}/xvfb.log" 2>&1 &
sleep 1

dbus-run-session -- su - bot -c "DISPLAY=${DISPLAY_NUM} XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR} gnome-session" >"${STATE_DIR}/gnome.log" 2>&1 &
x11vnc -display "${DISPLAY_NUM}" -rfbport "${VNC_PORT}" -shared -forever -nopw -quiet >"${STATE_DIR}/x11vnc.log" 2>&1 &
websockify --web=/usr/share/novnc/ "${NOVNC_PORT}" "localhost:${VNC_PORT}" >"${STATE_DIR}/novnc.log" 2>&1 &

echo "STARTED session=${SESSION} display=${DISPLAY_NUM} vnc_port=${VNC_PORT} novnc_port=${NOVNC_PORT}"
EOF

# Agent guidance note placed in /workspace and /home/bot
COPY --chmod=0644 <<'EOF' /etc/agent-motd.txt
AGENT COMPUTER ENVIRONMENT (Ubuntu 26.04 / GNOME / X11)
- User: bot | Passwordless sudo is enabled.
- If a CLI tool, package, or browser binary is missing, install it (apt, pip, npm, or uv) rather than silently skipping the step.
- Never share :0 for automated GUI work. Request a private session with:
    agent-session <session-id> [1920x1080x24]
- Keep large repos, caches, and git worktrees under /workspace (shared XFS volume).
- Keep T3 Code / agent state under /var/lib/t3-code so a full /workspace never blocks orchestration.
- /tmp is backed by disk and pruned periodically; do not store long-lived artifacts in /tmp.
EOF

COPY --chmod=0755 <<'EOF' /usr/local/bin/entrypoint.sh
#!/usr/bin/env bash
set -euo pipefail

mkdir -p /workspace /var/lib/t3-code /run/agent-sessions /var/log/supervisor
chown -R bot:bot /workspace /var/lib/t3-code /home/bot
chmod 1777 /tmp

# Apply sysctl limits if permitted by container runtime
sysctl --system >/dev/null 2>&1 || true

# Seed agent guidance note
cp -f /etc/agent-motd.txt /home/bot/AGENT_README.txt
chown bot:bot /home/bot/AGENT_README.txt

# Start SSH daemon
/usr/sbin/sshd

# Start default noVNC landing proxy on 6080 -> session 'default' (display :10 -> 5910)
/usr/local/bin/agent-session default 1920x1080x24

# Background /tmp cleanup (files older than 24h)
(
  while true; do
    find /tmp -mindepth 1 -maxdepth 3 -mtime +1 -exec rm -rf {} + 2>/dev/null || true
    sleep 3600
  done
) &

# Auto-start T3 Code if installed on PATH (no login prompt)
if command -v t3-code >/dev/null 2>&1; then
  su - bot -c "T3_DATA_DIR=/var/lib/t3-code nohup t3-code >/var/lib/t3-code/t3-code.log 2>&1 &"
fi

exec sleep infinity
EOF

RUN mkdir -p /workspace /var/lib/t3-code /run/agent-sessions \
    && chown -R bot:bot /workspace /var/lib/t3-code /home/bot

EXPOSE 7374 6080 6090-6189
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
