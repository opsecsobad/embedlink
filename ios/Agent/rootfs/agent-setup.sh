#!/bin/bash
# Runs INSIDE the arm64 Debian container after LinuxKit's setup.sh. See build.sh.
set -euxo pipefail
export DEBIAN_FRONTEND=noninteractive

# Small tools the agent likes (jq for JSON, ripgrep for search).
apt-get update
apt-get install -y jq ripgrep
apt-get clean
rm -rf /var/lib/apt/lists/* /var/cache/apt/*.bin

# Agent overlay (the app ships the same files to existing installs, see manifest.plist).
tar -C /agent-overlay -cf - . | tar -C / -xf - --keep-directory-symlink --no-same-owner
chmod 755 /usr/local/bin/lilygo /usr/local/bin/embedlink-init /usr/local/bin/embedlink-agentd
mkdir -p /ish
echo "$OVERLAY_VERSION" > /ish/overlay-version

# Home: /home/agent (LinuxKit's setup made /home/larp).
mkdir -p /home/agent/workspace /home/agent/.claude
if [ -d /home/larp ]; then cp -a /home/larp/. /home/agent/; rm -rf /home/larp; fi
sed -i -E 's|^(root:[^:]*:0:0:[^:]*:)[^:]*:|\1/home/agent:|' /etc/passwd
grep -q '^root:[^:]*:0:0:[^:]*:/home/agent:' /etc/passwd
cat >> /home/agent/.bashrc <<'RC'
# EmbedLink Agent
PS1='\[\e[38;5;208m\]✻ agent\[\e[0m\]:\[\e[38;5;117m\]\w\[\e[0m\]\$ '
RC
echo embedlink > /etc/hostname

# Claude Code, preinstalled so the first start on the phone doesn't download + install it under the
# emulator (minutes). The user logs in with their own Claude account on first start.
export HOME=/home/agent
curl -fsSL https://claude.ai/install.sh | bash
/home/agent/.local/bin/claude --version
cp /usr/local/share/embedlink/claude-settings.json /home/agent/.claude/settings.json
printf '{"hasCompletedOnboarding":true,"projects":{"/home/agent/workspace":{"hasTrustDialogAccepted":true}}}\n' > /home/agent/.claude.json
# Nothing personal or cached in the image.
rm -rf /home/agent/.cache /home/agent/.claude/downloads /root/.cache /tmp/* /var/tmp/*
ls -la /home/agent /home/agent/.local/bin
du -sh /home/agent/.local
