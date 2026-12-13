#!/bin/bash
# Run genai/setup.sh and editor/setup.sh against fake brew and apm commands
# and check which agents and editors they set up, with and without -a / -e.
# Usage: bash .github/scripts/test-setup-targets.sh
set -u

root=$(git rev-parse --show-toplevel) || exit 1
GENAI="${root}/genai/setup.sh"
EDITOR_SETUP="${root}/editor/setup.sh"
# Left to the OS to clear, since a recursive rm is not used in scripts here.
WORK=$(mktemp -d)
FAILED=0
PASSED=0

# Fakes that only log their calls. brew answers "brew list --cask <cask>"
# with exit 0 when the cask is in FAKE_BREW_CASKS, a space-separated list.
FAKE_DIR="${WORK}/fake-bin"
NOBREW_DIR="${WORK}/nobrew-bin"
export BREW_LOG="${WORK}/brew.log"
export APM_LOG="${WORK}/apm.log"
export FAKE_BREW_CASKS=""
mkdir -p "${FAKE_DIR}" "${NOBREW_DIR}"
cat >"${FAKE_DIR}/brew" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"${BREW_LOG}"
[[ "$1" == list && "$2" == --cask ]] || exit 1
for cask in ${FAKE_BREW_CASKS}; do
	[[ "${cask}" == "$3" ]] && exit 0
done
exit 1
EOF
cat >"${FAKE_DIR}/apm" <<'EOF'
#!/bin/bash
printf '%s @ %s\n' "$*" "${PWD}" >>"${APM_LOG}"
EOF
chmod +x "${FAKE_DIR}/brew" "${FAKE_DIR}/apm"
cp "${FAKE_DIR}/apm" "${NOBREW_DIR}/apm"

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

# expect_output <name> <pattern>
# Checks the last run printed a line matching the extended regex pattern.
expect_output() {
	if printf '%s\n' "${OUTPUT}" | grep -Eq -- "$2"; then
		pass
	else
		fail "$1" "no line matching '$2' in output ending:
$(printf '%s\n' "${OUTPUT}" | tail -n 5 || true)"
	fi
}

# run_setup <bin dir> <casks> <script> [args...]
# Runs a setup script with a fresh HOME, a PATH of the bin dir and the system
# directories only, so no real brew or apm is found, and fresh call logs.
# Leaves its output in OUTPUT and its exit code in RC.
run_setup() {
	local bin_dir=$1 casks=$2 script=$3
	shift 3
	HOME_DIR=$(mktemp -d "${WORK}/home.XXXXXX")
	: >"${BREW_LOG}"
	: >"${APM_LOG}"
	OUTPUT=$(HOME="${HOME_DIR}" PATH="${bin_dir}:/usr/bin:/bin" \
		FAKE_BREW_CASKS="${casks}" bash "${script}" "$@" 2>&1)
	RC=$?
}

# expect_linked <name> <path under HOME> <yes|no>
# Checks whether the last run left a symlink at that path.
expect_linked() {
	local got=no
	[[ -L "${HOME_DIR}/$2" ]] && got=yes
	expect_eq "$1" "$3" "${got}"
}

# expect_calls <name> <log> <count>
# Checks how many calls the fake that writes the log got in the last run.
expect_calls() {
	local count=0
	while read -r _; do
		count=$((count + 1))
	done <"$2"
	expect_eq "$1" "$3" "${count}"
}

CLAUDE_LINK=.claude/CLAUDE.md
CODEX_LINK=.codex/AGENTS.md
KIRO_LINK=.kiro/steering/AGENTS.md
VSCODE_LINK="Library/Application Support/Code/User/settings.json"
CURSOR_LINK="Library/Application Support/Cursor/User/settings.json"

# 1. Without -a, genai sets up every agent whose cask is installed and runs
# apm once, since apm install -g covers every agent.
run_setup "${FAKE_DIR}" "claude-code kiro-cli" "${GENAI}"
expect_eq "genai all subset: exit code" 0 "${RC}"
expect_linked "genai all subset: claude linked" "${CLAUDE_LINK}" yes
expect_linked "genai all subset: codex not linked" "${CODEX_LINK}" no
expect_linked "genai all subset: kiro linked" "${KIRO_LINK}" yes
expect_calls "genai all subset: apm once" "${APM_LOG}" 1
expect_output "genai all subset: detected" "Detected claude"
expect_output "genai all subset: skipped" "Skipped codex"

# 2. -l without -a links the same agents and leaves apm alone.
run_setup "${FAKE_DIR}" "claude-code kiro-cli" "${GENAI}" -l
expect_eq "genai link subset: exit code" 0 "${RC}"
expect_linked "genai link subset: claude linked" "${CLAUDE_LINK}" yes
expect_linked "genai link subset: codex not linked" "${CODEX_LINK}" no
expect_linked "genai link subset: kiro linked" "${KIRO_LINK}" yes
expect_calls "genai link subset: apm not called" "${APM_LOG}" 0

# 3. With no agent installed, genai warns and sets up nothing.
run_setup "${FAKE_DIR}" "" "${GENAI}"
expect_eq "genai none: exit code" 0 "${RC}"
expect_output "genai none: warning" "No supported agent"
expect_linked "genai none: claude not linked" "${CLAUDE_LINK}" no
expect_linked "genai none: codex not linked" "${CODEX_LINK}" no
expect_linked "genai none: kiro not linked" "${KIRO_LINK}" no
expect_calls "genai none: apm not called" "${APM_LOG}" 0

# 4. An explicit -a sets up that agent alone, without asking Homebrew.
run_setup "${FAKE_DIR}" "" "${GENAI}" -a codex -l
expect_eq "genai -a codex -l: exit code" 0 "${RC}"
expect_linked "genai -a codex -l: codex linked" "${CODEX_LINK}" yes
expect_linked "genai -a codex -l: claude not linked" "${CLAUDE_LINK}" no
expect_calls "genai -a codex -l: brew not called" "${BREW_LOG}" 0
expect_calls "genai -a codex -l: apm not called" "${APM_LOG}" 0

# 5. Without brew, genai cannot tell what is installed and asks for -a.
run_setup "${NOBREW_DIR}" "claude-code" "${GENAI}"
expect_eq "genai no brew: exit code" 1 "${RC}"
expect_output "genai no brew: suggests -a" "-a <agent>"
expect_linked "genai no brew: claude not linked" "${CLAUDE_LINK}" no
expect_calls "genai no brew: apm not called" "${APM_LOG}" 0

# 6. -i without -a runs apm once without asking Homebrew, since apm install
# -g covers every agent.
run_setup "${FAKE_DIR}" "" "${GENAI}" -i
expect_eq "genai -i: exit code" 0 "${RC}"
expect_calls "genai -i: apm once" "${APM_LOG}" 1
expect_calls "genai -i: brew not called" "${BREW_LOG}" 0
expect_linked "genai -i: claude not linked" "${CLAUDE_LINK}" no

# 7. Without -e, editor sets up every editor whose cask is installed.
run_setup "${FAKE_DIR}" "cursor" "${EDITOR_SETUP}" -l
expect_eq "editor link subset: exit code" 0 "${RC}"
expect_linked "editor link subset: cursor linked" "${CURSOR_LINK}" yes
expect_linked "editor link subset: vscode not linked" "${VSCODE_LINK}" no
expect_output "editor link subset: detected" "Detected cursor"
expect_output "editor link subset: skipped" "Skipped vscode"

# 8. With no editor installed, editor warns and sets up nothing.
run_setup "${FAKE_DIR}" "" "${EDITOR_SETUP}"
expect_eq "editor none: exit code" 0 "${RC}"
expect_output "editor none: warning" "No supported editor"
expect_linked "editor none: vscode not linked" "${VSCODE_LINK}" no
expect_linked "editor none: cursor not linked" "${CURSOR_LINK}" no

# 9. An explicit -e sets up that editor alone, without asking Homebrew.
run_setup "${FAKE_DIR}" "cursor" "${EDITOR_SETUP}" -e vscode -l
expect_eq "editor -e vscode -l: exit code" 0 "${RC}"
expect_linked "editor -e vscode -l: vscode linked" "${VSCODE_LINK}" yes
expect_linked "editor -e vscode -l: cursor not linked" "${CURSOR_LINK}" no
expect_calls "editor -e vscode -l: brew not called" "${BREW_LOG}" 0

# 10. Without brew, editor cannot tell what is installed and asks for -e.
run_setup "${NOBREW_DIR}" "visual-studio-code" "${EDITOR_SETUP}" -l
expect_eq "editor no brew: exit code" 1 "${RC}"
expect_output "editor no brew: suggests -e" "-e <editor>"
expect_linked "editor no brew: vscode not linked" "${VSCODE_LINK}" no

printf '%d passed, %d failed\n' "${PASSED}" "${FAILED}"
((FAILED == 0))
