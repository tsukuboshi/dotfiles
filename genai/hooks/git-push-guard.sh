#!/bin/bash
# PreToolUse hook (Bash): route every git push Claude runs to the user, and
# deny the pushes the user runs themselves: rewriting or deleting remote
# history, pushing to a default branch, and pushing anywhere but where a
# configured remote fetches from.
#
# A push this hook lets through gets "ask" rather than no output, because the
# ask rule Bash(git push:*) matches only commands that start with "git push"
# and misses forms such as "git -C <dir> push" (code.claude.com/docs/en/permissions).
#
# Any command holding the words git and push is a candidate, wherever they
# sit, so a path to git, a global option, an alias or a bash -c cannot hide
# a push. A plain "git [-C <dir>] push [options] <remote> <refspec>..." is
# read in full. Anything else goes to the user, unless its unquoted text
# names a force push, a deletion or a default branch.

decide() {
	jq -cn --arg d "$1" --arg r "git-push-guard: $2" '{hookSpecificOutput: {
		hookEventName: "PreToolUse",
		permissionDecision: $d,
		permissionDecisionReason: $r
	}}'
	exit 0
}

INPUT=$(cat)

if ! command -v jq >/dev/null 2>&1; then
	if [[ "${INPUT}" == *push* ]]; then
		printf '%s\n' '{"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": "git-push-guard: jq is not installed, so the command could not be checked"}}'
	fi
	exit 0
fi

if ! COMMAND=$(jq -er '.tool_input.command' <<<"${INPUT}" 2>/dev/null); then
	decide deny "could not read the hook input"
fi
CWD=$(jq -r '.cwd // empty' <<<"${INPUT}" 2>/dev/null)

# has_word <word> <text>
has_word() {
	[[ "$2" =~ (^|[^[:alnum:]_-])$1([^[:alnum:]_-]|$) ]]
}

# protected_branches <dir> <remote>
# Prints main, master and the remote's default branch, one per line.
protected_branches() {
	local ref
	printf '%s\n' main master
	if ref=$(git -C "$1" symbolic-ref --quiet --short "refs/remotes/$2/HEAD" 2>/dev/null); then
		printf '%s\n' "${ref#"$2"/}"
	fi
}

if ! has_word git "${COMMAND}"; then
	exit 0
fi
# Words that start a push: push itself and any alias that runs it.
push_words=(push)
while read -r key value; do
	if has_word push "${value}" && has_word "${key#alias.}" "${COMMAND}"; then
		push_words+=("${key#alias.}")
	fi
done < <(git -C "${CWD:-.}" config --get-regexp '^alias\.' 2>/dev/null || true)
if ! has_word push "${COMMAND}" && ((${#push_words[@]} == 1)); then
	exit 0
fi

cmd=${COMMAND% 2>&1}
plain_pattern='^[[:blank:]]*git([[:blank:]]+-C[[:blank:]]+[A-Za-z0-9._/~-]+)*[[:blank:]]+push([[:blank:]]+[A-Za-z0-9._/@:+=,%^~-]+)*[[:blank:]]*$'

if [[ ! "${cmd}" =~ ${plain_pattern} ]]; then
	# Judge the text the shell runs: drop a heredoc body and quoted strings,
	# which hold commit messages and search patterns.
	visible=${COMMAND}
	if [[ "${visible}" == *'<<'* ]]; then
		visible=${visible%%$'\n'*}
	fi
	visible=$(sed -E -e "s/'[^']*'//g" -e 's/"([^"\\]|\\.)*"//g' <<<"${visible}")
	# Each push word with its arguments, up to the next shell separator, so
	# another tool's -d or -f in the same line is not read as a push option.
	starts=$(
		IFS='|'
		printf '%s' "${push_words[*]}"
	)
	segments=$(grep -oE "(^|[^[:alnum:]_-])(${starts})([[:blank:]]+[^;&|()<>[:space:]]+)*" <<<"${visible}" || true)
	mapfile -t default_list < <(protected_branches "${CWD:-.}" origin || true)
	defaults=$(
		IFS='|'
		printf '%s' "${default_list[*]}"
	)
	danger_pattern="[[:blank:]](--force[^[:space:]]*|--mirror|--delete|--prune|-[A-Za-z]*[fd][A-Za-z]*|[+:][^[:space:]]+)([[:space:]]|$)|[[:blank:]:/](${defaults})([[:space:]~^@]|$)"
	if [[ "${segments}" =~ ${danger_pattern} ]]; then
		decide deny "the command names a force push, a deletion or a default branch (${BASH_REMATCH[0]# }); the user runs those"
	fi
	decide ask "this is not a plain git push that the guard can read; check the whole command before approving"
fi

if [[ -z "${CWD}" ]]; then
	decide deny "the hook input has no cwd to resolve the repository from"
fi

read -ra words <<<"${cmd}"
dir=${CWD}
i=1
while [[ "${words[i]}" == "-C" ]]; do
	path=${words[i + 1]}
	case "${path}" in
	\~) path=${HOME} ;;
	\~/*) path="${HOME}/${path#\~/}" ;;
	/*) ;;
	*) path="${dir}/${path}" ;;
	esac
	dir=${path}
	i=$((i + 2))
done
i=$((i + 1))

positionals=()
options_done=0
for word in "${words[@]:i}"; do
	if ((options_done == 0)) && [[ "${word}" == -* ]]; then
		case "${word}" in
		--) options_done=1 ;;
		--set-upstream | --verbose | --quiet | --dry-run | --follow-tags | --progress | --porcelain) ;;
		--*) decide deny "the option ${word} is left to the user" ;;
		*)
			if [[ ! "${word}" =~ ^-[uvqn]+$ ]]; then
				decide deny "the option ${word} is left to the user"
			fi
			;;
		esac
	else
		positionals+=("${word}")
	fi
done

if ! git -C "${dir}" rev-parse --git-dir >/dev/null 2>&1; then
	decide deny "${dir} is not a git repository"
fi
if ((${#positionals[@]} < 2)); then
	decide deny "name the remote and the branch, as in git push -u origin <branch>; without them push.default, remote.*.push and the upstream pick the target"
fi

remote=${positionals[0]}
remotes=$(git -C "${dir}" remote 2>/dev/null) || true
if ! grep -qxF -- "${remote}" <<<"${remotes}"; then
	decide deny "push only to a configured remote; ${remote} is not one"
fi
mirror=$(git -C "${dir}" config --get "remote.${remote}.mirror" 2>/dev/null) || true
if [[ "${mirror}" == "true" ]]; then
	decide deny "the remote ${remote} mirrors every ref, which force-pushes and deletes"
fi
fetch_url=$(git -C "${dir}" remote get-url "${remote}" 2>/dev/null)
push_url=$(git -C "${dir}" remote get-url --push --all "${remote}" 2>/dev/null)
if [[ -z "${fetch_url}" || "${push_url}" != "${fetch_url}" ]]; then
	decide deny "pushes to ${remote} go to ${push_url//$'\n'/, }, not to ${fetch_url}, where it fetches from"
fi

mapfile -t protected < <(protected_branches "${dir}" "${remote}" || true)

targets=()
for refspec in "${positionals[@]:1}"; do
	if [[ "${refspec}" == +* ]]; then
		decide deny "a + refspec force-pushes; the user runs force pushes"
	fi
	target=${refspec}
	if [[ "${refspec}" == *:* ]]; then
		if [[ -z "${refspec%%:*}" ]]; then
			decide deny "a refspec with an empty source deletes the remote branch"
		fi
		target=${refspec#*:}
	fi
	if [[ "${target}" == "HEAD" || "${target}" == "@" ]]; then
		if ! target=$(git -C "${dir}" symbolic-ref --quiet --short HEAD 2>/dev/null); then
			decide deny "HEAD is detached; name the branch to push"
		fi
	fi
	if [[ "${target}" =~ [:~^@{}*?] ]]; then
		decide deny "could not read the refspec ${refspec}; name the branch plainly"
	fi
	# git resolves refs/heads/x, heads/x and x to the same remote branch.
	name=${target#refs/}
	name=${name#heads/}
	for branch in "${protected[@]}"; do
		if [[ "${name}" == "${branch}" ]]; then
			decide deny "pushing to the default branch ${branch} is left to the user"
		fi
	done
	targets+=("${name}")
done

decide ask "push ${targets[*]} to ${remote} (${push_url})"
