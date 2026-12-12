#!/bin/bash
# Stop, StopFailure, Notification, PermissionRequest and PreToolUse hook: Send
# a toast notification only when a human must reply, that is when the agent
# finishes, stops with an error, waits for approval, or asks a question
# (AskUserQuestion) or for plan approval (ExitPlanMode), titled with an emoji
# for that type and subtitled with the repository and branch of cwd. A
# PermissionRequest names the tool and, for Bash, the command, since the
# Notification hook can miss a dialog that a PreToolUse hook asked for. A Stop
# with background tasks or session crons notifies nothing, since the session
# resumes by itself, and so does a PreToolUse for any other tool. It prints
# nothing and exits 0, so it never affects a tool call or a permission dialog.
# Supports Claude Code, Codex CLI and Kiro, which send fewer fields.

INPUT=$(cat)

# Extract control flags in a single jq call. The separator is not whitespace, since read merges runs of whitespace IFS
# and an empty agent_id would then take the event name.
IFS=$'\x1f' read -r STOP_HOOK_ACTIVE AGENT_ID HOOK_EVENT < <(
	jq -r '[
    (.stop_hook_active // false | tostring),
    (.agent_id // "" | tostring),
    (.hook_event_name // "" | tostring)
  ] | join("\u001f")' <<<"${INPUT}" || true
)

# Detect caller: `turn_id` is a Codex-specific field
if jq -e '.turn_id' <<<"${INPUT}" >/dev/null 2>&1; then
	TITLE="Codex"
	GROUP="codex"
else
	TITLE="Claude Code"
	GROUP="claude-code"
fi

# Prevent loop caused by stop hook
[[ "${STOP_HOOK_ACTIVE}" == "true" ]] && exit 0

# Skip notification for sub-agent completion, but not for a sub-agent waiting
# for approval or an answer, which still needs a human
[[ -n "${AGENT_ID}" && ("${HOOK_EVENT}" == "Stop" || "${HOOK_EVENT}" == "StopFailure") ]] && exit 0

# Skip if terminal-notifier is not installed
command -v terminal-notifier &>/dev/null || exit 0

# Notification type, or "skip" when no human is needed. Codex and Kiro send
# none of these fields, so their turns end as done.
KIND=$(jq -r '
  if .hook_event_name == "Notification" then "approval"
  elif .hook_event_name == "PermissionRequest" then "permission"
  elif .hook_event_name == "StopFailure" then "error"
  elif .hook_event_name == "PreToolUse" and .tool_name == "AskUserQuestion" then "question"
  elif .hook_event_name == "PreToolUse" and .tool_name == "ExitPlanMode" then "plan"
  elif .hook_event_name == "PreToolUse" then "skip"
  elif [.background_tasks, .session_crons] | any(type == "array" and length > 0) then "skip"
  else "done" end' <<<"${INPUT}" || true)

case "${KIND}" in
skip) exit 0 ;;
approval)
	ICON="🔔"
	MESSAGE_FILTER='.message // empty'
	FALLBACK="Waiting for approval"
	;;
permission)
	KIND="approval"
	ICON="🔔"
	MESSAGE_FILTER='select(.tool_name) | if (.tool_input.command | type) == "string"
	  then "\(.tool_name): \(.tool_input.command)" else .tool_name end'
	FALLBACK="Waiting for approval"
	;;
error)
	ICON="⚠️"
	MESSAGE_FILTER='.error // empty | "Stopped with error: \(.)"'
	FALLBACK="Stopped with error"
	;;
question)
	ICON="❓"
	MESSAGE_FILTER='.tool_input.questions[0].question // empty'
	FALLBACK="Waiting for your answer"
	;;
plan)
	ICON="📋"
	MESSAGE_FILTER='empty'
	FALLBACK="Waiting for plan approval"
	;;
*)
	KIND="done"
	ICON="✅"
	MESSAGE_FILTER='.last_assistant_message // empty'
	FALLBACK="Task completed"
	;;
esac

# Message is read separately to preserve byte-level truncation (head -c)
MESSAGE=$(jq -r "${MESSAGE_FILTER}" <<<"${INPUT}" | head -c 200 || true)
[[ -z "${MESSAGE}" ]] && MESSAGE="${FALLBACK}"
TITLE="${ICON} ${TITLE}"

# Subtitle: "<repo> (<branch>)" of cwd, or the directory name outside a
# repository. A worktree shows the repository it belongs to, the parent of the
# common git directory.
CWD=$(jq -r '.cwd // empty' <<<"${INPUT}" || true)
REPO=""
BRANCH=""
SUBTITLE=""
if [[ -n "${CWD}" && -d "${CWD}" ]]; then
	if COMMON_DIR=$(git -C "${CWD}" rev-parse --path-format=absolute --git-common-dir 2>/dev/null); then
		REPO=$(basename "$(dirname "${COMMON_DIR}")")
		BRANCH=$(git -C "${CWD}" symbolic-ref --short -q HEAD 2>/dev/null ||
			git -C "${CWD}" rev-parse --short HEAD 2>/dev/null || true)
	else
		REPO=$(basename "${CWD}")
	fi
	SUBTITLE="${REPO}"
	[[ -n "${BRANCH}" ]] && SUBTITLE="${REPO} (${BRANCH})"
fi
SUBTITLE_OPTS=()
[[ -n "${SUBTITLE}" ]] && SUBTITLE_OPTS=(-subtitle "${SUBTITLE}")

# A notice replaces only an earlier one of the same type from the same
# repository and branch.
for part in "${REPO}" "${BRANCH}" "${KIND}"; do
	[[ -n "${part}" ]] && GROUP="${GROUP}:${part}"
done

# Detect terminal application
case "${TERM_PROGRAM:-}" in
vscode) BUNDLE_ID="com.microsoft.VSCode" ;;
iTerm.app) BUNDLE_ID="com.googlecode.iterm2" ;;
Apple_Terminal) BUNDLE_ID="com.apple.Terminal" ;;
ghostty) BUNDLE_ID="com.mitchellh.ghostty" ;;
WezTerm) BUNDLE_ID="com.github.wez.wezterm" ;;
*) BUNDLE_ID="" ;;
esac

ACTIVATE_OPTS=()
[[ -n "${BUNDLE_ID}" ]] && ACTIVATE_OPTS=(-activate "${BUNDLE_ID}")

# In VS Code, a click also raises the window of the session's repository,
# found by its title through System Events, since opening the folder with the
# code CLI opened a new window even when one already showed it.
# CLAUDE_PROJECT_DIR, the directory Claude Code started in, comes before cwd,
# so a subagent in a worktree still targets the main window; Codex and Kiro set
# none and use cwd. terminal-notifier runs -execute under /bin/sh with a minimal
# PATH, so the paths are absolute. -activate stays as the fallback if no window
# matches or the permission is missing.
EXECUTE_OPTS=()
if [[ "${BUNDLE_ID}" == "com.microsoft.VSCode" ]]; then
	FOLDER="${CLAUDE_PROJECT_DIR:-}"
	[[ -n "${FOLDER}" && -d "${FOLDER}" ]] || FOLDER="${CWD}"
	if [[ -n "${FOLDER}" && -d "${FOLDER}" ]]; then
		FOLDER=$(git -C "${FOLDER}" rev-parse --show-toplevel 2>/dev/null || printf '%s' "${FOLDER}")
		HOOK_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
		EXECUTE_OPTS=(-execute "$(printf '%q %q %q' /usr/bin/osascript "${HOOK_DIR}/raise-vscode-window.applescript" "$(basename "${FOLDER}")")")
	fi
fi

terminal-notifier \
	-title "${TITLE}" \
	-message "${MESSAGE}" \
	"${SUBTITLE_OPTS[@]}" \
	-group "${GROUP}" \
	"${ACTIVATE_OPTS[@]}" \
	"${EXECUTE_OPTS[@]}" >/dev/null 2>&1 &
wait "$!" 2>/dev/null || true

exit 0
