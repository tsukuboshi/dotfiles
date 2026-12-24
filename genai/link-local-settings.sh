#!/bin/bash
# Link a project's .claude/settings.local.json to the machine-local settings
# that dotfiles keeps out of git, so the sandbox keys there, which Claude Code
# reads from a project's local settings but not from a file passed with
# --settings, apply in every project.
# Usage: link-local-settings.sh [--force] <settings-file> <project-dir>
#   --force  put a file of the project's own in the trash and link in its
#            place, after its settings have been moved to the shared file
set -u

force=false
if [[ "${1:-}" == --force ]]; then
	force=true
	shift
fi
if (($# != 2)); then
	sed -n '6,8s/^# \{0,1\}//p' "$0" >&2
	exit 1
fi
settings=$1
dir=$2
target="${dir}/.claude/settings.local.json"

# A machine without the shared file gets no link, which would point nowhere.
[[ -f "${settings}" ]] || exit 0

# Only a project in a git work tree, where a global gitignore keeps the link
# out of commits; outside one, as in the home directory, nothing is made.
[[ "$(git -C "${dir}" rev-parse --is-inside-work-tree 2>/dev/null || true)" == true ]] || exit 0

# A link is left as it is, even one to another file: it was put there on
# purpose, by this script or by hand.
[[ -L "${target}" ]] && exit 0

# A file of the project's own is kept: it may hold settings for that project
# alone, such as the permissions Claude Code saves there. With --force it goes
# to the trash, where it can be restored, never deleted.
if [[ -e "${target}" ]]; then
	if ! ${force}; then
		printf 'link-local-settings: %s is a file of its own, so the sandbox settings in %s do not apply there\n' \
			"${target}" "${settings}" >&2
		exit 0
	fi
	trash "${target}" || exit 1
fi

mkdir -p "${dir}/.claude" && ln -s "${settings}" "${target}"
