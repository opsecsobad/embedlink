#!/bin/bash
# Exercises embedlink-agentd on Linux with a fake `claude` (sign-in with a bad then a good code, Remote Control,
# stop, start again). No Debian/iPhone needed: ios/Agent/tests/test-agentd.sh
set -uo pipefail
D=$(cd "$(dirname "$0")/.." && pwd)/overlay/RootfsPatch.bundle/files/usr/local/bin/embedlink-agentd
T=$(mktemp -d)
trap 'kill "$DP" 2>/dev/null; sleep 1; rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/home" "$T/files/.agent" "$T/share"
echo '{}' >"$T/share/claude-settings.json"
cat >"$T/bin/claude" <<'FAKE'
#!/bin/bash
case "$1" in
auth)
    echo "If the browser didn't open, visit:"; echo "https://claude.ai/oauth/authorize?fake=1"
    while printf 'Paste code here if prompted > ' && read -r c; do
        if [ "$c" = "good#code" ]; then mkdir -p "$HOME/.claude"; echo '{}' >"$HOME/.claude/.credentials.json"; echo ok; exit 0; fi
        echo "Invalid code"
    done
    exit 1 ;;
remote-control)
    sleep 1; printf 'Remote Control active\n  \e]8;;https://claude.ai/code/session_test\a https://claude.ai/code/session_test\e]8;;\a\n'; sleep 600 ;;
esac
FAKE
chmod +x "$T/bin/claude"
EMBEDLINK_PATH_PREFIX=$T/bin EMBEDLINK_AGENT_HOME=$T/home EMBEDLINK_FILES=$T/files EMBEDLINK_SHARE=$T/share \
    setsid bash "$D" &
DP=$!
fails=0
expect() { # expect STATE [url-substring] (waits up to 10 s)
    local s=""
    for _ in $(seq 1 20); do
        s=$(jq -r '.state + " " + .url + " " + .message' "$T/files/.agent/state.json" 2>/dev/null)
        [[ "$s" == "$1"* && "$s" == *"${2:-}"* ]] && { echo "ok   $1 ${2:-}"; return; }
        sleep 0.5
    done
    echo "FAIL want '$1 ${2:-}', got '$s'"; fails=$((fails + 1))
}
A=$T/files/.agent
expect stopped
echo "run 1" >"$A/want";         expect login "oauth/authorize"
echo "bad" >"$A/login-code";     expect login "didn't work"
echo "good#code" >"$A/login-code"; expect running "session_test"
echo "stop 2" >"$A/want";        expect stopped
pgrep -f "$T/bin/claude remote-control" >/dev/null && { echo "FAIL claude still running after stop"; fails=$((fails + 1)); }
echo "run 3" >"$A/want";         expect running "session_test"   # signed in already: no login
echo "stop 4" >"$A/want";        expect stopped
jq -e '.hasCompletedOnboarding and .projects[].hasTrustDialogAccepted' "$T/home/.claude.json" >/dev/null || { echo "FAIL .claude.json"; fails=$((fails + 1)); }
[ "$fails" -eq 0 ] && echo "all good" || { echo "$fails failed"; exit 1; }
