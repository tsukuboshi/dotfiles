#!/bin/bash
# Feed fixed hook inputs to genai/hooks/toast-notify.sh and check the
# terminal-notifier arguments it builds.
# Usage: bash .github/scripts/test-toast-notify.sh
set -u

root=$(git rev-parse --show-toplevel) || exit 1
HOOK="${root}/genai/hooks/toast-notify.sh"
# Left to the OS to clear, since a recursive rm is not used in scripts here.
WORK=$(mktemp -d)
FAILED=0
PASSED=0

# A fake terminal-notifier logging one argument per line, so the cases run
# the same on Linux, where the real one does not exist.
NOTIFIER_DIR="${WORK}/notifier-bin"
export NOTIFIER_STUB_LOG="${WORK}/notifier.log"
mkdir -p "${NOTIFIER_DIR}"
cat >"${NOTIFIER_DIR}/terminal-notifier" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" >"${NOTIFIER_STUB_LOG}"
EOF
chmod +x "${NOTIFIER_DIR}/terminal-notifier"
PATH="${NOTIFIER_DIR}:${PATH}"
unset TERM_PROGRAM CLAUDE_PROJECT_DIR

pass() {
	PASSED=$((PASSED + 1))
}

fail() {
	FAILED=$((FAILED + 1))
	printf 'FAIL: %s\n  %s\n' "$1" "$2"
}

# expect_eq <name> <want> <got>
expect_eq() {
	if [[ "$3" == "$2" ]]; then
		pass
	else
		fail "$1" "want '$2', got '$3'"
	fi
}

# run_hook <input>
# Runs the hook on input with a fresh stub log, leaving its exit code in RC.
run_hook() {
	# Moved aside rather than emptied, so "notified" tells no call apart from
	# a call with no arguments.
	[[ -e "${NOTIFIER_STUB_LOG}" ]] && mv "${NOTIFIER_STUB_LOG}" "${WORK}/notifier.old"
	printf '%s' "$1" | bash "${HOOK}" >/dev/null 2>&1
	RC=$?
}

# notified
# Prints "yes" when the last run called terminal-notifier, or "no".
notified() {
	if [[ -e "${NOTIFIER_STUB_LOG}" ]]; then echo yes; else echo no; fi
}

# arg <flag>
# Prints the argument after flag in the last call, or nothing.
arg() {
	local prev="" line
	[[ -e "${NOTIFIER_STUB_LOG}" ]] || return 0
	while IFS= read -r line; do
		if [[ "${prev}" == "$1" ]]; then
			printf '%s\n' "${line}"
			return 0
		fi
		prev=${line}
	done <"${NOTIFIER_STUB_LOG}"
}

# has_flag <flag>
# Prints "yes" when the last call passed flag, or "no".
has_flag() {
	if [[ -e "${NOTIFIER_STUB_LOG}" ]] && grep -qx -- "$1" "${NOTIFIER_STUB_LOG}"; then
		echo yes
	else
		echo no
	fi
}

# expect_notice <name> <title> <message>
# Checks the hook exited 0 and notified with that title and message.
expect_notice() {
	local got
	expect_eq "$1: exit code" 0 "${RC}"
	got=$(notified)
	expect_eq "$1: notified" yes "${got}"
	got=$(arg -title)
	expect_eq "$1: title" "$2" "${got}"
	got=$(arg -message)
	expect_eq "$1: message" "$3" "${got}"
}

# 1. The notification type shows as an emoji before the title.
run_hook '{"hook_event_name":"Notification","notification_type":"permission_prompt","message":"Claude needs your permission to use Bash"}'
expect_notice "approval" "🔔 Claude Code" "Claude needs your permission to use Bash"

run_hook '{"hook_event_name":"Notification","notification_type":"permission_prompt"}'
expect_notice "approval without a message" "🔔 Claude Code" "Waiting for approval"

# A permission dialog about to show, which the Notification hook can miss,
# names the tool and, for Bash, the command.
run_hook '{"hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"git status"}}'
expect_notice "permission request" "🔔 Claude Code" "Bash: git status"

run_hook '{"hook_event_name":"PermissionRequest","tool_name":"Write","tool_input":{"file_path":"/tmp/a.txt","content":"a"}}'
expect_notice "permission request without a command" "🔔 Claude Code" "Write"

run_hook '{"hook_event_name":"PermissionRequest","tool_input":{}}'
expect_notice "permission request without a tool" "🔔 Claude Code" "Waiting for approval"

# Output from a PermissionRequest hook could be read as a decision, so it
# prints none and the dialog still shows.
out=$(printf '%s' '{"hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"git status"}}' | bash "${HOOK}" 2>/dev/null)
expect_eq "permission request: exit code" 0 "$?"
expect_eq "permission request: no output" "" "${out}"

run_hook '{"hook_event_name":"StopFailure","error":"rate_limit"}'
expect_notice "stopped with error" "⚠️ Claude Code" "Stopped with error: rate_limit"

run_hook '{"hook_event_name":"StopFailure"}'
expect_notice "stopped with an unknown error" "⚠️ Claude Code" "Stopped with error"

run_hook '{"hook_event_name":"Stop","last_assistant_message":"Done","background_tasks":[],"session_crons":[]}'
expect_notice "no background tasks or crons" "✅ Claude Code" "Done"

run_hook '{"hook_event_name":"Stop"}'
expect_notice "done without a message" "✅ Claude Code" "Task completed"

# A question or a plan before the tool runs waits for a human.
run_hook '{"hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Which branch?"},{"question":"Second?"}]}}'
expect_notice "question" "❓ Claude Code" "Which branch?"

run_hook '{"hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_input":{}}'
expect_notice "question without questions" "❓ Claude Code" "Waiting for your answer"

run_hook '{"hook_event_name":"PreToolUse","tool_name":"ExitPlanMode","tool_input":{"plan":"# Plan"}}'
expect_notice "plan" "📋 Claude Code" "Waiting for plan approval"

# Output from a PreToolUse hook could steer the tool call, so it prints none.
out=$(printf '%s' '{"hook_event_name":"PreToolUse","tool_name":"ExitPlanMode"}' | bash "${HOOK}" 2>/dev/null)
expect_eq "plan: no output" "" "${out}"

# Codex and Kiro send none of the fields above, so they show as done.
run_hook '{"hook_event_name":"Stop","turn_id":"t1","last_assistant_message":"Fixed it"}'
expect_notice "codex" "✅ Codex" "Fixed it"

run_hook '{"last_assistant_message":"Kiro finished"}'
expect_notice "no event name" "✅ Claude Code" "Kiro finished"

# 2. A message is cut to its first 200 bytes.
long=$(printf 'x%.0s' {1..250})
run_hook "{\"last_assistant_message\":\"${long}\"}"
expect_notice "long message" "✅ Claude Code" "${long:0:200}"

run_hook "{\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"AskUserQuestion\",\"tool_input\":{\"questions\":[{\"question\":\"${long}\"}]}}"
expect_notice "long question" "❓ Claude Code" "${long:0:200}"

run_hook "{\"hook_event_name\":\"PermissionRequest\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"${long}\"}}"
long_command="Bash: ${long}"
expect_notice "long command" "🔔 Claude Code" "${long_command:0:200}"

# 3. Inputs that notify nothing.
run_hook '{"hook_event_name":"Stop","agent_id":"a1","last_assistant_message":"sub"}'
expect_eq "subagent: exit code" 0 "${RC}"
got=$(notified)
expect_eq "subagent: not notified" no "${got}"

run_hook '{"hook_event_name":"StopFailure","agent_id":"a1","error":"rate_limit"}'
expect_eq "subagent error: exit code" 0 "${RC}"
got=$(notified)
expect_eq "subagent error: not notified" no "${got}"

# A subagent waiting for approval still needs a human.
run_hook '{"hook_event_name":"Notification","agent_id":"a1","message":"Approve Bash"}'
expect_notice "subagent approval" "🔔 Claude Code" "Approve Bash"

run_hook '{"hook_event_name":"PermissionRequest","agent_id":"a1","tool_name":"Bash","tool_input":{"command":"git status"}}'
expect_notice "subagent permission request" "🔔 Claude Code" "Bash: git status"

run_hook '{"hook_event_name":"PreToolUse","agent_id":"a1","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Which file?"}]}}'
expect_notice "subagent question" "❓ Claude Code" "Which file?"

# The session resumes by itself when its background tasks finish.
run_hook '{"hook_event_name":"Stop","last_assistant_message":"Started the build","background_tasks":[{"id":"b1"}]}'
expect_eq "background tasks running: exit code" 0 "${RC}"
got=$(notified)
expect_eq "background tasks running: not notified" no "${got}"

# A scheduled wake-up resumes the session too.
run_hook '{"hook_event_name":"Stop","last_assistant_message":"Waiting","session_crons":[{"id":"c1"}]}'
expect_eq "session crons: exit code" 0 "${RC}"
got=$(notified)
expect_eq "session crons: not notified" no "${got}"

# Any other tool runs without a human.
run_hook '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"ls"}}'
expect_eq "other tool: exit code" 0 "${RC}"
got=$(notified)
expect_eq "other tool: not notified" no "${got}"

run_hook '{"hook_event_name":"Stop","stop_hook_active":true}'
expect_eq "stop hook active: exit code" 0 "${RC}"
got=$(notified)
expect_eq "stop hook active: not notified" no "${got}"

# 4. The subtitle names the repository and branch of cwd. The repositories
# get no config from the machine, and a commit, so HEAD names one.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null

# new_repo <dir>
# Creates a repository on branch main with one commit.
new_repo() {
	git -c init.defaultBranch=main init -q --template= "$1"
	git -C "$1" config user.name test
	git -C "$1" config user.email test@example.com
	git -C "$1" commit -q --allow-empty -m init
}

# expect_subtitle <name> <cwd> <want>
# Checks a Stop run in cwd notified with that subtitle.
expect_subtitle() {
	local got
	run_hook "{\"hook_event_name\":\"Stop\",\"cwd\":\"$2\"}"
	expect_notice "$1" "✅ Claude Code" "Task completed"
	got=$(arg -subtitle)
	expect_eq "$1: subtitle" "$3" "${got}"
}

new_repo "${WORK}/alpha"
expect_subtitle "repository" "${WORK}/alpha" "alpha (main)"

mkdir -p "${WORK}/alpha/sub/dir"
expect_subtitle "repository subdirectory" "${WORK}/alpha/sub/dir" "alpha (main)"

git -C "${WORK}/alpha" worktree add -q -b feature "${WORK}/alpha-feature"
expect_subtitle "worktree" "${WORK}/alpha-feature" "alpha (feature)"

new_repo "${WORK}/detached"
git -C "${WORK}/detached" switch -q --detach
hash=$(git -C "${WORK}/detached" rev-parse --short HEAD)
expect_subtitle "detached HEAD" "${WORK}/detached" "detached (${hash})"

mkdir -p "${WORK}/plain"
expect_subtitle "not a repository" "${WORK}/plain" "plain"

run_hook '{"hook_event_name":"Stop"}'
got=$(has_flag -subtitle)
expect_eq "no cwd: no subtitle" no "${got}"

run_hook "{\"hook_event_name\":\"Stop\",\"cwd\":\"${WORK}/missing\"}"
expect_eq "missing cwd: exit code" 0 "${RC}"
got=$(has_flag -subtitle)
expect_eq "missing cwd: no subtitle" no "${got}"

# 5. Each repository, branch and type gets its own group, so a notice
# replaces only an earlier one of the same kind from the same place.
# group_of <input>
# Prints the -group the hook passes for input.
group_of() {
	run_hook "$1"
	arg -group
}

g=$(group_of "{\"hook_event_name\":\"Stop\",\"cwd\":\"${WORK}/alpha\"}")
expect_eq "group: repository" "claude-code:alpha:main:done" "${g}"
g=$(group_of "{\"hook_event_name\":\"Notification\",\"cwd\":\"${WORK}/alpha\"}")
expect_eq "group: type" "claude-code:alpha:main:approval" "${g}"
# A permission request replaces the Notification for the same dialog.
g=$(group_of "{\"hook_event_name\":\"PermissionRequest\",\"tool_name\":\"Bash\",\"cwd\":\"${WORK}/alpha\"}")
expect_eq "group: permission request" "claude-code:alpha:main:approval" "${g}"
g=$(group_of "{\"hook_event_name\":\"Stop\",\"cwd\":\"${WORK}/alpha-feature\"}")
expect_eq "group: branch" "claude-code:alpha:feature:done" "${g}"
g=$(group_of "{\"hook_event_name\":\"Stop\",\"turn_id\":\"t1\",\"cwd\":\"${WORK}/detached\"}")
expect_eq "group: codex" "codex:detached:${hash}:done" "${g}"
g=$(group_of "{\"hook_event_name\":\"StopFailure\",\"cwd\":\"${WORK}/plain\"}")
expect_eq "group: not a repository" "claude-code:plain:error" "${g}"
g=$(group_of '{"hook_event_name":"Stop"}')
expect_eq "group: no cwd" "claude-code:done" "${g}"
g=$(group_of "{\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"AskUserQuestion\",\"cwd\":\"${WORK}/alpha\"}")
expect_eq "group: question" "claude-code:alpha:main:question" "${g}"
g=$(group_of "{\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"ExitPlanMode\",\"cwd\":\"${WORK}/alpha\"}")
expect_eq "group: plan" "claude-code:alpha:main:plan" "${g}"

# 6. In VS Code, clicking the toast raises the window of the session's
# repository by its title with osascript, rather than opening the folder with
# the code CLI, which opened a new window. The tools dir gives a PATH with a
# fake code in place of the real one.
APPLESCRIPT="${root}/genai/hooks/raise-vscode-window.applescript"
TOOLS_DIR="${WORK}/tools-bin"
mkdir -p "${TOOLS_DIR}"
for tool in cat jq git head basename dirname; do
	tool_path=$(command -v "${tool}") || exit 1
	ln -s "${tool_path}" "${TOOLS_DIR}/${tool}"
done
printf '#!/bin/sh\n' >"${TOOLS_DIR}/code"
chmod +x "${TOOLS_DIR}/code"

# run_click <term program> <project dir> <input>
# Runs the hook with those TERM_PROGRAM and CLAUDE_PROJECT_DIR.
run_click() {
	[[ -e "${NOTIFIER_STUB_LOG}" ]] && mv "${NOTIFIER_STUB_LOG}" "${WORK}/notifier.old"
	printf '%s' "$3" | TERM_PROGRAM=$1 PATH="${NOTIFIER_DIR}:${TOOLS_DIR}" CLAUDE_PROJECT_DIR=$2 "${BASH}" "${HOOK}" >/dev/null 2>&1
	RC=$?
}

# clicked
# Splits the last call's -execute command into words as terminal-notifier's
# /bin/sh does, printing one per line, without running osascript.
clicked() {
	local command
	command=$(arg -execute)
	[[ -n "${command}" ]] || return 0
	PATH=/usr/bin:/bin /bin/sh -c "printf '%s\\n' ${command}"
}

# expect_click <name> <window name>
# Checks a click on the last call runs osascript on the script with that
# window name as separate words.
expect_click() {
	local want got
	want=$(printf '%s\n' /usr/bin/osascript "${APPLESCRIPT}" "$2")
	got=$(clicked)
	expect_eq "$1" "${want}" "${got}"
}

run_click vscode "${WORK}/alpha/sub/dir" "{\"hook_event_name\":\"Stop\",\"cwd\":\"${WORK}/alpha/sub/dir\"}"
expect_eq "click: exit code" 0 "${RC}"
expect_click "click: raises the repository's window" alpha
got=$(arg -activate)
expect_eq "click: still activates VS Code" "com.microsoft.VSCode" "${got}"

# A subagent in a worktree still targets the window the session started in.
run_click vscode "${WORK}/alpha" "{\"hook_event_name\":\"Notification\",\"agent_id\":\"a1\",\"cwd\":\"${WORK}/alpha-feature\"}"
expect_click "click: worktree raises the project dir's window" alpha

# Codex and Kiro set no CLAUDE_PROJECT_DIR, so cwd is used.
run_click vscode "" "{\"hook_event_name\":\"Stop\",\"cwd\":\"${WORK}/alpha-feature\"}"
expect_click "click: no project dir raises cwd's repository" alpha-feature

run_click vscode "${WORK}/missing" "{\"hook_event_name\":\"Stop\",\"cwd\":\"${WORK}/alpha/sub/dir\"}"
expect_click "click: missing project dir raises cwd's repository" alpha

run_click vscode "" "{\"hook_event_name\":\"Stop\",\"cwd\":\"${WORK}/plain\"}"
expect_click "click: not a repository raises cwd" plain

# A name with a space and a single quote reaches osascript as one argument.
odd="${WORK}/it's a repo"
new_repo "${odd}"
run_click vscode "${odd}" "{\"hook_event_name\":\"Stop\",\"cwd\":\"${odd}\"}"
expect_click "click: quoted name" "it's a repo"

# The code CLI is no longer run, even when it is on PATH.
got=$(arg -execute)
case "${got}" in
*code\ * | code*) fail "click: no code CLI" "execute runs code: ${got}" ;;
*) pass ;;
esac

if [[ -f "${APPLESCRIPT}" ]]; then pass; else fail "click: script exists" "missing ${APPLESCRIPT}"; fi

# The script compiles, where macOS provides osacompile.
if command -v osacompile >/dev/null; then
	if out=$(osacompile -o "${WORK}/raise.scpt" "${APPLESCRIPT}" 2>&1); then
		pass
	else
		fail "click: script compiles" "${out}"
	fi
else
	echo "SKIP: osacompile not found, AppleScript not compiled"
fi

# Outside VS Code, or with no directory, a click only activates the app.
run_click iTerm.app "${WORK}/alpha" "{\"hook_event_name\":\"Stop\",\"cwd\":\"${WORK}/alpha\"}"
got=$(has_flag -execute)
expect_eq "iTerm: no execute" no "${got}"
got=$(arg -activate)
expect_eq "iTerm: activates iTerm" "com.googlecode.iterm2" "${got}"

run_click vscode "" '{"hook_event_name":"Stop"}'
expect_eq "no directory: exit code" 0 "${RC}"
got=$(has_flag -execute)
expect_eq "no directory: no execute" no "${got}"
got=$(arg -activate)
expect_eq "no directory: activates VS Code" "com.microsoft.VSCode" "${got}"

printf '%d passed, %d failed\n' "${PASSED}" "${FAILED}"
((FAILED == 0))
