#!/bin/bash
# Keeps the Mac from idle-sleeping for as long as its sleep setting after the
# main agent ends a turn, by starting "caffeinate -i -t <seconds>" detached.
# Claude Code holds its own caffeinate only while a turn runs, so without this
# the Mac could sleep as soon as a turn ends, before the user has read it. Only
# -i is passed, so the display can still turn off.
# The seconds come from CLAUDE_SLEEP_GRACE_SECONDS when it is a positive
# integer, else from the system sleep minutes of the power source in use
# ("pmset -g"), else 900. With a sleep setting of 0 the Mac never idle-sleeps,
# so nothing is started.
# A later Stop of the same session replaces its caffeinate, recorded by PID in
# "${CLAUDE_SLEEP_GRACE_DIR:-${TMPDIR:-/tmp}/claude-sleep-grace-${UID}}/<session_id>.pid".
# Usage: sleep-grace.sh, from Stop and StopFailure, with the hook input on stdin.
# Prints nothing.

INPUT=$(cat)

# The unit separator keeps an empty field in place, where a tab, being
# whitespace to read, would let the next field slide into it.
IFS=$'\x1f' read -r SESSION_ID AGENT_ID STOP_HOOK_ACTIVE < <(
	jq -r '[
	  (.session_id // "" | tostring),
	  (.agent_id // "" | tostring),
	  (.stop_hook_active // false | tostring)
	] | join("\u001f")' <<<"${INPUT}" 2>/dev/null || true
)

# A subagent ending says nothing about the main agent's turn, and with
# stop_hook_active the turn goes on.
[[ -z "${AGENT_ID}" && "${STOP_HOOK_ACTIVE}" != true ]] || exit 0
command -v caffeinate >/dev/null 2>&1 || exit 0
# The session ID becomes a file name, so only a plain name is accepted.
[[ "${SESSION_ID}" =~ ^[A-Za-z0-9_-]+$ ]] || exit 0

# macOS gives each user their own TMPDIR, but the /tmp fallback is shared, so
# the UID keeps users apart there, as in genai/statusline/state-path.sh.
PID_FILE="${CLAUDE_SLEEP_GRACE_DIR:-${TMPDIR:-/tmp}/claude-sleep-grace-${UID}}/${SESSION_ID}.pid"

# The line whose first field is exactly "sleep", not displaysleep or disksleep.
SLEEP_MINUTES=$({ pmset -g 2>/dev/null || true; } | awk '$1 == "sleep" { print $2; exit }')
if [[ "${CLAUDE_SLEEP_GRACE_SECONDS-}" =~ ^[1-9][0-9]*$ ]]; then
	GRACE_SECONDS=${CLAUDE_SLEEP_GRACE_SECONDS}
elif [[ "${SLEEP_MINUTES}" =~ ^[0-9]+$ ]]; then
	GRACE_SECONDS=$((10#${SLEEP_MINUTES} * 60))
else
	GRACE_SECONDS=900
fi

# The recorded PID may have ended and been reused by another process, so it is
# killed only while it still belongs to caffeinate. comm can be a full path.
OLD_PID=$(cat "${PID_FILE}" 2>/dev/null || true)
if [[ "${OLD_PID}" =~ ^[0-9]+$ ]]; then
	OLD_COMM=$(ps -o comm= -p "${OLD_PID}" 2>/dev/null || true)
	if [[ "${OLD_COMM##*/}" == caffeinate ]]; then
		kill "${OLD_PID}" 2>/dev/null
	fi
fi

((GRACE_SECONDS > 0)) || exit 0

# Detached from the hook's input and output, so it outlives the hook and
# Claude Code does not wait for it.
nohup caffeinate -i -t "${GRACE_SECONDS}" </dev/null >/dev/null 2>&1 &
NEW_PID=$!
disown

# Written whole and then moved, so a concurrent Stop never reads half a PID.
mkdir -p "${PID_FILE%/*}" 2>/dev/null || exit 0
tmp_file=$(mktemp "${PID_FILE}.XXXXXX" 2>/dev/null) || exit 0
if ! { printf '%s\n' "${NEW_PID}" >"${tmp_file}" &&
	mv -f "${tmp_file}" "${PID_FILE}" 2>/dev/null; }; then
	rm -f "${tmp_file}"
fi

exit 0
