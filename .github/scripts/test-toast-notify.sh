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

run_hook '{"hook_event_name":"StopFailure","error":"rate_limit"}'
expect_notice "stopped with error" "⚠️ Claude Code" "Stopped with error: rate_limit"

run_hook '{"hook_event_name":"StopFailure"}'
expect_notice "stopped with an unknown error" "⚠️ Claude Code" "Stopped with error"

run_hook '{"hook_event_name":"Stop","last_assistant_message":"Started the build","background_tasks":[{"id":"b1"}]}'
expect_notice "background tasks running" "⏳ Claude Code" "Started the build"

run_hook '{"hook_event_name":"Stop","last_assistant_message":"Done","background_tasks":[]}'
expect_notice "no background tasks" "✅ Claude Code" "Done"

run_hook '{"hook_event_name":"Stop"}'
expect_notice "done without a message" "✅ Claude Code" "Task completed"

# Codex and Kiro send none of the fields above, so they show as done.
run_hook '{"hook_event_name":"Stop","turn_id":"t1","last_assistant_message":"Fixed it"}'
expect_notice "codex" "✅ Codex" "Fixed it"

run_hook '{"last_assistant_message":"Kiro finished"}'
expect_notice "no event name" "✅ Claude Code" "Kiro finished"

# 2. A message is cut to its first 200 bytes.
long=$(printf 'x%.0s' {1..250})
run_hook "{\"last_assistant_message\":\"${long}\"}"
expect_notice "long message" "✅ Claude Code" "${long:0:200}"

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
g=$(group_of "{\"hook_event_name\":\"Stop\",\"cwd\":\"${WORK}/alpha-feature\"}")
expect_eq "group: branch" "claude-code:alpha:feature:done" "${g}"
g=$(group_of "{\"hook_event_name\":\"Stop\",\"turn_id\":\"t1\",\"cwd\":\"${WORK}/detached\"}")
expect_eq "group: codex" "codex:detached:${hash}:done" "${g}"
g=$(group_of "{\"hook_event_name\":\"StopFailure\",\"cwd\":\"${WORK}/plain\"}")
expect_eq "group: not a repository" "claude-code:plain:error" "${g}"
g=$(group_of '{"hook_event_name":"Stop","background_tasks":[1]}')
expect_eq "group: no cwd" "claude-code:background" "${g}"

# 6. In VS Code, clicking the toast opens the session's repository with the
# code CLI, so its window comes to the front. A fake code logs its arguments,
# and the tools dir lets a PATH leave out the real code.
CODE_DIR="${WORK}/code-bin"
export CODE_STUB_LOG="${WORK}/code.log"
mkdir -p "${CODE_DIR}"
cat >"${CODE_DIR}/code" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" >"${CODE_STUB_LOG}"
EOF
chmod +x "${CODE_DIR}/code"
TOOLS_DIR="${WORK}/tools-bin"
mkdir -p "${TOOLS_DIR}"
for tool in cat jq git head basename dirname; do
	tool_path=$(command -v "${tool}") || exit 1
	ln -s "${tool_path}" "${TOOLS_DIR}/${tool}"
done

# run_click <term program> <path> <project dir> <input>
# Runs the hook with those TERM_PROGRAM, PATH and CLAUDE_PROJECT_DIR.
run_click() {
	[[ -e "${NOTIFIER_STUB_LOG}" ]] && mv "${NOTIFIER_STUB_LOG}" "${WORK}/notifier.old"
	printf '%s' "$4" | TERM_PROGRAM=$1 PATH=$2 CLAUDE_PROJECT_DIR=$3 "${BASH}" "${HOOK}" >/dev/null 2>&1
	RC=$?
}

# clicked
# Runs the last call's -execute command as terminal-notifier does, under
# /bin/sh with a minimal PATH, and prints the arguments code got.
clicked() {
	local command
	command=$(arg -execute)
	[[ -n "${command}" ]] || return 0
	[[ -e "${CODE_STUB_LOG}" ]] && mv "${CODE_STUB_LOG}" "${WORK}/code.old"
	PATH=/usr/bin:/bin /bin/sh -c "${command}" >/dev/null 2>&1
	[[ -e "${CODE_STUB_LOG}" ]] && cat "${CODE_STUB_LOG}"
}

VSCODE_PATH="${CODE_DIR}:${NOTIFIER_DIR}:${TOOLS_DIR}"
alpha_top=$(git -C "${WORK}/alpha" rev-parse --show-toplevel)

run_click vscode "${VSCODE_PATH}" "${WORK}/alpha/sub/dir" "{\"hook_event_name\":\"Stop\",\"cwd\":\"${WORK}/alpha/sub/dir\"}"
expect_eq "click: exit code" 0 "${RC}"
got=$(clicked)
expect_eq "click: opens the repository" "${alpha_top}" "${got}"
got=$(arg -activate)
expect_eq "click: still activates VS Code" "com.microsoft.VSCode" "${got}"

# A subagent in a worktree still targets the window the session started in.
run_click vscode "${VSCODE_PATH}" "${WORK}/alpha" "{\"hook_event_name\":\"Notification\",\"agent_id\":\"a1\",\"cwd\":\"${WORK}/alpha-feature\"}"
got=$(clicked)
expect_eq "click: worktree opens the project dir" "${alpha_top}" "${got}"

# Codex and Kiro set no CLAUDE_PROJECT_DIR, so cwd is used.
feature_top=$(git -C "${WORK}/alpha-feature" rev-parse --show-toplevel)
run_click vscode "${VSCODE_PATH}" "" "{\"hook_event_name\":\"Stop\",\"cwd\":\"${WORK}/alpha-feature\"}"
got=$(clicked)
expect_eq "click: no project dir opens cwd's repository" "${feature_top}" "${got}"

run_click vscode "${VSCODE_PATH}" "${WORK}/missing" "{\"hook_event_name\":\"Stop\",\"cwd\":\"${WORK}/alpha/sub/dir\"}"
got=$(clicked)
expect_eq "click: missing project dir opens cwd's repository" "${alpha_top}" "${got}"

run_click vscode "${VSCODE_PATH}" "" "{\"hook_event_name\":\"Stop\",\"cwd\":\"${WORK}/plain\"}"
got=$(clicked)
expect_eq "click: not a repository opens cwd" "${WORK}/plain" "${got}"

# A path with a space and a single quote reaches code as one argument.
odd="${WORK}/it's a repo"
new_repo "${odd}"
odd_top=$(git -C "${odd}" rev-parse --show-toplevel)
run_click vscode "${VSCODE_PATH}" "${odd}" "{\"hook_event_name\":\"Stop\",\"cwd\":\"${odd}\"}"
got=$(clicked)
expect_eq "click: quoted path" "${odd_top}" "${got}"

# Without the code CLI, or outside VS Code, or with no directory, a click
# only activates the app.
run_click vscode "${NOTIFIER_DIR}:${TOOLS_DIR}" "${WORK}/alpha" "{\"hook_event_name\":\"Stop\",\"cwd\":\"${WORK}/alpha\"}"
expect_eq "no code CLI: exit code" 0 "${RC}"
got=$(has_flag -execute)
expect_eq "no code CLI: no execute" no "${got}"
got=$(arg -activate)
expect_eq "no code CLI: activates VS Code" "com.microsoft.VSCode" "${got}"

run_click iTerm.app "${VSCODE_PATH}" "${WORK}/alpha" "{\"hook_event_name\":\"Stop\",\"cwd\":\"${WORK}/alpha\"}"
got=$(has_flag -execute)
expect_eq "iTerm: no execute" no "${got}"
got=$(arg -activate)
expect_eq "iTerm: activates iTerm" "com.googlecode.iterm2" "${got}"

run_click vscode "${VSCODE_PATH}" "" '{"hook_event_name":"Stop"}'
expect_eq "no directory: exit code" 0 "${RC}"
got=$(has_flag -execute)
expect_eq "no directory: no execute" no "${got}"
got=$(arg -activate)
expect_eq "no directory: activates VS Code" "com.microsoft.VSCode" "${got}"

printf '%d passed, %d failed\n' "${PASSED}" "${FAILED}"
((FAILED == 0))
