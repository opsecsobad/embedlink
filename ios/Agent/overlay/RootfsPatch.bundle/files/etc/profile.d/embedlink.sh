# EmbedLink Agent (shipped by the app's rootfs overlay).
# Claude Code runs interpreted (no JIT) on the phone: skip everything that isn't needed.
export DISABLE_AUTOUPDATER=1
export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1
export DISABLE_TELEMETRY=1 DISABLE_ERROR_REPORTING=1 DISABLE_BUG_COMMAND=1
export CLAUDE_CODE_DISABLE_TERMINAL_TITLE=1
# Shell commands are slow here; give them room before Claude Code gives up on them.
export BASH_DEFAULT_TIMEOUT_MS=600000 BASH_MAX_TIMEOUT_MS=3600000
export API_TIMEOUT_MS=900000
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac
alias nmap='nmap --unprivileged'
# Agent page Terminal: the agent's logs again (Ctrl-C to stop).
agent-log() { local a=${EMBEDLINK_FILES:-/mnt/iPhone}/.agent; tail -n 60 -F "$a/agentd.log" "$a/login.log" "$a/claude.log"; }
