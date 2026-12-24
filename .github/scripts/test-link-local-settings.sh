#!/bin/bash
# Run genai/link-local-settings.sh on scratch directories and check that it
# links a project's .claude/settings.local.json to the shared local settings
# only where nothing is there yet, and replaces a file of its own only with
# --force, through trash so it can be restored.
# Usage: bash .github/scripts/test-link-local-settings.sh
set -u

root=$(git rev-parse --show-toplevel) || exit 1
SCRIPT="${root}/genai/link-local-settings.sh"
FAILED=0
PASSED=0

# A template, since mktemp alone ignores TMPDIR on macOS and a sandbox may
# allow writes only under TMPDIR.
tmp=${TMPDIR:-/tmp}
work=$(mktemp -d "${tmp%/}/test-link-local-settings.XXXXXX") || exit 1

SETTINGS="${work}/shared/settings.local.json"
mkdir -p "${work}/shared"
printf '{}\n' >"${SETTINGS}"

pass() {
	PASSED=$((PASSED + 1))
}

fail() {
	FAILED=$((FAILED + 1))
	printf 'FAIL: %s\n  %s\n' "$1" "$2"
}

# new_repo <name>: makes an empty git repository and prints its path. It is
# made by hand, since the script only asks git whether the directory is in a
# work tree, and a sandbox can refuse the .git/config that git init writes.
new_repo() {
	local dir="${work}/$1"
	mkdir -p "${dir}/.git/objects" "${dir}/.git/refs"
	printf 'ref: refs/heads/main\n' >"${dir}/.git/HEAD"
	printf '%s\n' "${dir}"
}

# run_link <args...>: runs the script, leaving its output in OUTPUT and its
# exit code in RC.
run_link() {
	OUTPUT=$(bash "${SCRIPT}" "$@" 2>&1)
	RC=$?
}

# link_of <path>: prints where the link at path points, or nothing.
link_of() {
	readlink "$1" 2>/dev/null || true
}

repo=$(new_repo fresh)
target="${repo}/.claude/settings.local.json"
run_link "${SETTINGS}" "${repo}"
link=$(link_of "${target}")
if ((RC == 0)) && [[ -L "${target}" && "${link}" == "${SETTINGS}" ]]; then
	pass
else
	fail "a project with no local settings gets a link to the shared file" \
		"got exit ${RC}, link '${link}': ${OUTPUT}"
fi

run_link "${SETTINGS}" "${repo}"
link=$(link_of "${target}")
if ((RC == 0)) && [[ "${link}" == "${SETTINGS}" && -z "${OUTPUT}" ]]; then
	pass
else
	fail "a project already linked is left as it is, quietly" \
		"got exit ${RC}, link '${link}': ${OUTPUT}"
fi

repo=$(new_repo own)
own="${repo}/.claude/settings.local.json"
mkdir -p "${repo}/.claude"
printf '{"own":true}\n' >"${own}"
run_link "${SETTINGS}" "${repo}"
content=$(<"${own}")
if ((RC == 0)) && [[ ! -L "${own}" && "${content}" == '{"own":true}' && "${OUTPUT}" == *"${own}"* ]]; then
	pass
else
	fail "a project with local settings of its own keeps them, and is told so" \
		"got exit ${RC}, content '${content}': ${OUTPUT}"
fi

nogit="${work}/nogit"
mkdir -p "${nogit}"
run_link "${SETTINGS}" "${nogit}"
if ((RC == 0)) && [[ ! -e "${nogit}/.claude" ]]; then
	pass
else
	fail "a directory outside any repository gets no .claude" "got exit ${RC}: ${OUTPUT}"
fi

repo=$(new_repo nosettings)
run_link "${work}/shared/missing.json" "${repo}"
if ((RC == 0)) && [[ ! -e "${repo}/.claude" && ! -L "${repo}/.claude/settings.local.json" ]]; then
	pass
else
	fail "no link is made to a shared file that does not exist" "got exit ${RC}: ${OUTPUT}"
fi

# A trash stub that moves what it is given into a directory of its own, so
# the test sees the file was put where it can be restored, not deleted.
stub_dir="${work}/stub"
mkdir -p "${stub_dir}" "${work}/trashed"
cat >"${stub_dir}/trash" <<'EOF'
#!/bin/sh
for f; do mv "$f" "$TRASH_STUB_DIR/"; done
EOF
chmod +x "${stub_dir}/trash"
repo=$(new_repo forced)
forced="${repo}/.claude/settings.local.json"
mkdir -p "${repo}/.claude"
printf '{"own":true}\n' >"${forced}"
OUTPUT=$(TRASH_STUB_DIR="${work}/trashed" PATH="${stub_dir}:${PATH}" \
	bash "${SCRIPT}" --force "${SETTINGS}" "${repo}" 2>&1)
RC=$?
link=$(link_of "${forced}")
trashed=$(cat "${work}/trashed/settings.local.json" 2>/dev/null || true)
if ((RC == 0)) && [[ "${link}" == "${SETTINGS}" && "${trashed}" == '{"own":true}' ]]; then
	pass
else
	fail "--force puts a file of the project's own in the trash and links in its place" \
		"got exit ${RC}, link '${link}', trashed '${trashed}': ${OUTPUT}"
fi

printf '%d passed, %d failed\n' "${PASSED}" "${FAILED}"
((FAILED == 0))
