#!/bin/bash
# PreToolUse hook (Write): make Claude look up current versions before it
# creates a file that pins dependencies.
#
# Versions written from memory are often a major release or more behind, and
# upgrading after the fact means another branch, another review and, once
# released, another release. So the first Write that creates such a file in a
# session is denied, with a reason telling Claude to check each dependency's
# registry for the newest version released at least COOLDOWN_DAYS ago. The
# cooldown skips releases too new to have been vetted, which is when a
# hijacked release is usually caught and pulled.
#
# The hook cannot tell whether Claude did look the versions up, so a second
# Write of the same path in the session passes. Only new files are checked:
# an existing file may hold back a version on purpose. When the input cannot
# be read, or the session has no usable ID to record the denial under, the
# Write passes, since without a record the hook would deny it for good.
#
# Denied paths are recorded one per line in
# "${CLAUDE_DEP_COOLDOWN_STATE_DIR:-${TMPDIR:-/tmp}/claude-dep-cooldown-${UID}}/<session_id>".

COOLDOWN_DAYS=3

INPUT=$(cat)

{
	IFS= read -r TOOL_NAME
	IFS= read -r SESSION_ID
	IFS= read -r CWD
	IFS= read -r FILE_PATH
} < <(jq -r '(.tool_name // ""), (.session_id // ""), (.cwd // ""),
	(.tool_input.file_path // "")' <<<"${INPUT}" 2>/dev/null || true)

if [[ "${TOOL_NAME:-}" != "Write" || -z "${FILE_PATH:-}" ]]; then
	exit 0
fi
if [[ "${FILE_PATH}" != /* ]]; then
	FILE_PATH="${CWD:-${PWD}}/${FILE_PATH}"
fi
if [[ -e "${FILE_PATH}" ]]; then
	exit 0
fi

# Files that pin versions of packages, actions, images, tools or providers.
# Lockfiles are left out, since a package manager writes them.
name=${FILE_PATH##*/}
case "${name}" in
package.json | deno.json | deno.jsonc | composer.json | \
	pyproject.toml | Pipfile | requirements*.txt | \
	Cargo.toml | go.mod | Gemfile | pom.xml | build.gradle | build.gradle.kts | \
	pubspec.yaml | Package.swift | \
	Dockerfile | Dockerfile.* | *.Dockerfile | Containerfile | \
	compose.yml | compose.yaml | docker-compose*.yml | docker-compose*.yaml | \
	action.yml | action.yaml | .pre-commit-config.yaml | \
	mise.toml | .mise.toml | .tool-versions | \
	versions.tf | terraform.tf | providers.tf) ;;
*)
	case "${FILE_PATH}" in
	*/.github/workflows/*.yml | */.github/workflows/*.yaml | */mise/config.toml) ;;
	*) exit 0 ;;
	esac
	;;
esac

# The record of denied paths, in a directory that must be the user's own and
# no symlink, since the /tmp fallback is shared with other users.
if [[ ! "${SESSION_ID}" =~ ^[A-Za-z0-9_-]+$ ]]; then
	exit 0
fi
state_dir="${CLAUDE_DEP_COOLDOWN_STATE_DIR:-${TMPDIR:-/tmp}/claude-dep-cooldown-${UID}}"
[[ -d "${state_dir}" ]] || mkdir -m 700 "${state_dir}" 2>/dev/null
if [[ ! -d "${state_dir}" || -L "${state_dir}" || ! -O "${state_dir}" ||
	-L "${state_dir}/${SESSION_ID}" ]]; then
	exit 0
fi
state_file="${state_dir}/${SESSION_ID}"
if [[ -f "${state_file}" ]] && grep -Fxq -- "${FILE_PATH}" "${state_file}"; then
	exit 0
fi
printf '%s\n' "${FILE_PATH}" >>"${state_file}" || exit 0

# BSD date takes -v, GNU date -d.
cutoff=$(date -u -v-"${COOLDOWN_DAYS}"d +%F 2>/dev/null ||
	date -u -d "${COOLDOWN_DAYS} days ago" +%F)

reason="dep-cooldown-guard: ${name} is a new file that pins dependency versions. \
Versions from memory are often outdated, so before writing it, look up every \
package, action, image, tool and provider it names in its registry, and use \
the newest stable version released on or before ${cutoff} (UTC), \
${COOLDOWN_DAYS} days ago; skip anything newer, which has not had time to be \
vetted. Read release dates from the registry, not from memory, for example: \
npm view <pkg> time --json; https://pypi.org/pypi/<pkg>/json (upload_time); \
https://crates.io/api/v1/crates/<crate>/versions (created_at); \
https://proxy.golang.org/<module>/@v/<version>.info (Time); \
https://rubygems.org/api/v1/versions/<gem>.json (created_at); \
https://hub.docker.com/v2/repositories/<namespace>/<repo>/tags (last_updated); \
and for GitHub Actions, Terraform providers and mise tools, \
https://api.github.com/repos/<owner>/<repo>/releases (published_at). \
Pin a GitHub Action to the full commit SHA of that release's tag, with the \
version in a comment. Then Write the same path again; this hook lets the \
second attempt in this session through."

jq -cn --arg r "${reason}" '{hookSpecificOutput: {
	hookEventName: "PreToolUse",
	permissionDecision: "deny",
	permissionDecisionReason: $r
}}'
