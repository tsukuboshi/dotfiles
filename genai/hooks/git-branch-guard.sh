#!/bin/bash
# PreToolUse hook (Bash): route every command that may force-delete a local
# branch to the user.
#
# The ask rule Bash(git branch -D:*) is not enough. In auto mode an ask rule
# does not show the user a dialog but goes to the classifier, which usually
# approves, while a hook's "ask" always prompts the user. A prefix rule also
# misses forms such as "git -C <dir> branch -D".
#
# The hook only ever asks and never denies, so it errs toward asking: any
# command holding git and branch (or an alias that runs branch) asks when its
# text, quotes included, holds -D, or a delete option together with a force
# option, in short or (abbreviated) long form.

decide() {
	jq -cn --arg r "git-branch-guard: $1" '{hookSpecificOutput: {
		hookEventName: "PreToolUse",
		permissionDecision: "ask",
		permissionDecisionReason: $r
	}}'
	exit 0
}

INPUT=$(cat)

if ! command -v jq >/dev/null 2>&1; then
	if [[ "${INPUT}" == *branch* ]]; then
		printf '%s\n' '{"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "ask", "permissionDecisionReason": "git-branch-guard: jq is not installed, so the command could not be checked"}}'
	fi
	exit 0
fi

if ! COMMAND=$(jq -er '.tool_input.command' <<<"${INPUT}" 2>/dev/null); then
	decide "could not read the hook input"
fi
CWD=$(jq -r '.cwd // empty' <<<"${INPUT}" 2>/dev/null)

# has_word <word> <text>
has_word() {
	[[ "$2" =~ (^|[^[:alnum:]_-])$1([^[:alnum:]_-]|$) ]]
}

if ! has_word git "${COMMAND}"; then
	exit 0
fi
# The text to inspect: the command, plus the value of each alias it uses that
# runs branch, so an alias's own options are read too.
text=${COMMAND}
found=0
if has_word branch "${COMMAND}"; then
	found=1
fi
while read -r key value; do
	if has_word branch "${value}" && has_word "${key#alias.}" "${COMMAND}"; then
		found=1
		text+=" ${value}"
	fi
done < <(git -C "${CWD:-.}" config --get-regexp '^alias\.' 2>/dev/null || true)
if ((found == 0)); then
	exit 0
fi

# Quotes and shell separators end a token, so a quoted or bash -c option is
# read like a bare one. -d '' reads every line, and reaching the end of the
# text makes read return 1.
read -r -d '' -a tokens <<<"${text//[\"\';&|()]/ }" || true
delete='' force=''
for token in "${tokens[@]}"; do
	if [[ "${token}" =~ ^-[A-Za-z]*D[A-Za-z]*$ ]]; then
		decide "the command may force-delete a local branch (${token}); check it before approving"
	fi
	if [[ "${token}" =~ ^(--d[a-z-]*|-[A-Za-z]*d[A-Za-z]*)$ ]]; then
		delete=${token}
	fi
	if [[ "${token}" =~ ^(--f[a-z-]*|-[A-Za-z]*f[A-Za-z]*)$ ]]; then
		force=${token}
	fi
done
if [[ -n "${delete}" && -n "${force}" ]]; then
	decide "the command may force-delete a local branch (${delete} ${force}); check it before approving"
fi
