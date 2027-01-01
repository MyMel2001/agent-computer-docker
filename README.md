# agent-computer-docker

An Ubuntu 26.04 X11/GNOME desktop container built for multi-agent coding, browser/Electron testing, and human takeover via **noVNC** and **SSH (port 7374)**. Inspired by `t3os` (shoutout to Theo), extended for containerized multi-agent orchestration.

## Quick Start

1. Save `Dockerfile`, `compose.yaml`, and `README.md` in a working directory.
2. Build and start:

   docker compose up -d --build

3. Connect:
   - **SSH:** `ssh bot@<host> -p 7374` (password: `pa$5wd`)
   - **noVNC (default session):** `http://<host>:6080/vnc.html`

## Key Differences from Stock Ubuntu

- **Tooling & install-on-demand note:** Common CLI utilities, Node.js, and Python are preinstalled, and `/home/bot/AGENT_README.txt` instructs agents to install missing tools instead of silently degrading.
- **Passwordless `sudo`:** `bot` has `NOPASSWD:ALL` in `/etc/sudoers.d/90-bot-nopasswd`.
- **Per-session X11 displays:** Run `agent-session <session-id> [WxHxD]` to launch an isolated `Xvfb` + `gnome-session` + `x11vnc` + `websockify` stack so parallel agents do not fight over one cursor.
- **No sleep & automatic recovery:** `restart: unless-stopped` brings the container back after crashes/hangs; no disk passphrase prompt blocks boot; `t3-code` auto-starts if installed.
- **Shared XFS workspace & isolated T3 storage:** `/workspace` is intended for an XFS volume (supporting reflinks/worktrees), while `/var/lib/t3-code` isolates T3 Code state from disk exhaustion.
- **Disk-backed `/tmp` with pruning:** `/tmp` is not a `tmpfs` mount and is pruned hourly for files older than 24 hours.
- **Sandbox & watcher limits:** Sets `kernel.apparmor_restrict_unprivileged_userns=0` and higher `fs.inotify.*` limits (note: Docker/host `sysctl` restrictions may require setting these on the host daemon as well).
- **Consistent Bash & SSH environment:** `/bin/bash` is enforced with `PATH` exported in `ENV` and `sshd_config.d/agent.conf`.

## Using with Other Agents (Beyond T3 Code)

- **SSH / MCP / CLI agents:** Point any agent's SSH/remote executor at `bot@<host>:7374` with `BASH_ENV` or login shell defaulting to Bash.
- **GUI / computer-use agents:** Allocate a session ID per task (`agent-session task-42`), read `DISPLAY` from its output, drive input with `xdotool`/`wmctrl` or Playwright, and share the corresponding `noVNC` port with a human for takeover.
- **Shared artifacts:** Keep repos in `/workspace/repos` and per-task worktrees in `/workspace/worktrees/<task-id>`.
