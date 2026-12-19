#!/bin/bash
# Feed plans to plan-lint.sh the way Claude Code runs it before ExitPlanMode,
# and check which plans it turns back and for what.
# Usage: bash .github/scripts/test-plan-lint.sh

# Each case builds its input inline with "$(...)" so it reads on one line.
# A builder that fails leaves the input empty, which the expect_* helpers
# fail instead of feeding to the hook, so its masked status is not needed.
# shellcheck disable=SC2312

set -u

root=$(git rev-parse --show-toplevel) || exit 1
HOOK="${root}/genai/hooks/plan-lint.sh"
FAILED=0
PASSED=0

# The directories are left to the OS to clear, since a recursive rm is not
# used in scripts here. The template names TMPDIR, since a bare mktemp -d on
# macOS uses the user's temp dir even when TMPDIR points elsewhere.
WORK=$(mktemp -d "${TMPDIR:-/tmp}/test-plan-lint.XXXXXX") || exit 1
CLAUDE_PLAN_LINT_STATE_DIR="${WORK}/state"
export CLAUDE_PLAN_LINT_STATE_DIR

# A directory outside any repository, a repository that commits to its
# default branch, and one that works on branches.
NOGIT="${WORK}/nogit"
TRUNK="${WORK}/trunk"
BRANCHED="${WORK}/branched"
# The repositories are made by hand, since the hook only asks git where the
# top level is, and a sandbox can refuse the .git/config that git init writes.
for repo in "${TRUNK}" "${BRANCHED}"; do
	mkdir -p "${repo}/.git/objects" "${repo}/.git/refs"
	printf 'ref: refs/heads/main\n' >"${repo}/.git/HEAD"
done
mkdir -p "${NOGIT}"
printf '# repo\n\n## トランクベース開発\n\nmain へ直接コミットする。\n' >"${TRUNK}/CLAUDE.md"

pass() {
	PASSED=$((PASSED + 1))
}

fail() {
	FAILED=$((FAILED + 1))
	printf 'FAIL: %s\n  %s\n' "$1" "$2"
}

# Each call gets a session of its own unless the case names one, so the
# warnings recorded for one case do not let the next one through.
SESSION_SEQ=0
next_session() {
	SESSION_SEQ=$((SESSION_SEQ + 1))
	SESSION="case-${SESSION_SEQ}"
}

# plan_input <plan> [cwd] [session]
# The input of a PreToolUse hook for ExitPlanMode carrying the plan inline.
plan_input() {
	jq -cn --arg plan "$1" --arg cwd "${2:-${NOGIT}}" --arg sid "${3:-${SESSION}}" \
		'{session_id: $sid, cwd: $cwd, hook_event_name: "PreToolUse",
		  tool_name: "ExitPlanMode", tool_input: {plan: $plan}}'
}

# run_hook <name> <input>
# Runs the hook on input, leaving its stdout and stderr in OUTPUT and its exit
# code in RC. A case whose input came out empty fails here instead.
run_hook() {
	if [[ -z "$2" ]]; then
		fail "$1" "the case built no input"
		return 1
	fi
	OUTPUT=$(printf '%s' "$2" | bash "${HOOK}" 2>&1)
	RC=$?
}

# expect_deny <name> <input> <id>
# Checks that the hook denies the plan and names the check <id>.
expect_deny() {
	local name=$1 want=$3 output got reason
	run_hook "$1" "$2" || return
	output=${OUTPUT}
	got=$(jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"${output}" 2>/dev/null)
	reason=$(jq -r '.hookSpecificOutput.permissionDecisionReason // empty' <<<"${output}" 2>/dev/null)
	if [[ "${got}" == "deny" && "${reason}" == *"[${want}]"* ]]; then
		pass
	else
		fail "${name}" "want deny naming [${want}], got exit ${RC}: ${output}"
	fi
}

# expect_no_id <name> <input> <id>
# Checks that the hook does not name the check <id>, whatever it decides.
expect_no_id() {
	local name=$1 want=$3 output
	run_hook "$1" "$2" || return
	output=${OUTPUT}
	if ((RC == 0)) && [[ "${output}" != *"[${want}]"* ]]; then
		pass
	else
		fail "${name}" "want no [${want}], got exit ${RC}: ${output}"
	fi
}

# expect_silent <name> <input>
# Checks that the hook lets the plan through: exit 0 with no output.
expect_silent() {
	local name=$1 output rc
	run_hook "$1" "$2" || return
	output=${OUTPUT} rc=${RC}
	if ((rc == 0)) && [[ -z "${output}" ]]; then
		pass
	else
		fail "${name}" "want exit 0 and no output, got exit ${rc}: ${output}"
	fi
}

# A plan with every section a plan needs, and nothing else to object to.
GOOD=$'# 計画\n\n## Context\n\n理由。\n\n## 変更\n\n- a を直す\n\n## 検証\n\n`bash test.sh` が exit 0 になる。\n'

# --- Inputs the hook leaves alone ---

next_session
expect_silent "a tool other than ExitPlanMode is ignored" \
	"$(jq -cn '{session_id: "x", cwd: "/", tool_name: "Bash", tool_input: {command: "ls"}}')"
next_session
expect_silent "ExitPlanMode with no plan to read passes" \
	"$(jq -cn --arg cwd "${NOGIT}" '{session_id: "x", cwd: $cwd, tool_name: "ExitPlanMode", tool_input: {}}')"
next_session
expect_silent "a complete plan outside a repository passes" "$(plan_input "${GOOD}")"

# --- context / verification ---

next_session
expect_deny "a plan without a Context section is denied" \
	"$(plan_input $'# 計画\n\n## 変更\n\n- a\n\n## 検証\n\n確かめる。\n')" context
next_session
expect_no_id "a 背景 heading counts as the Context section" \
	"$(plan_input $'# 計画\n\n## 背景\n\n理由。\n\n## 検証\n\n確かめる。\n')" context
next_session
expect_deny "a plan without a verification section is denied" \
	"$(plan_input $'# 計画\n\n## Context\n\n理由。\n\n## 変更\n\n- a\n')" verification
next_session
expect_no_id "a Verification heading counts as the verification section" \
	"$(plan_input $'# 計画\n\n## Context\n\n理由。\n\n## Verification\n\nrun it.\n')" verification
next_session
expect_deny "Context mentioned only in body text does not count" \
	"$(plan_input $'# 計画\n\nContext は省く。\n\n## 検証\n\n確かめる。\n')" context

# --- forbidden-command ---

# with_code <code>: GOOD with a fenced block holding <code> added.
with_code() {
	# shellcheck disable=SC2016 # the backticks are the Markdown fence
	printf '%s\n```bash\n%s\n```\n' "${GOOD}" "$1"
}

# expect_reason <name> <input> <text>
# Checks that the hook denies the plan with <text> in its reason.
expect_reason() {
	local name=$1 want=$3 reason
	run_hook "$1" "$2" || return
	reason=$(jq -r '.hookSpecificOutput.permissionDecisionReason // empty' <<<"${OUTPUT}" 2>/dev/null)
	if [[ "${reason}" == *"${want}"* ]]; then
		pass
	else
		fail "${name}" "want a reason holding '${want}', got: ${OUTPUT}"
	fi
}

for cmd in "rm -rf build" "git checkout main" "git restore ." "git clean -fd" \
	"git reset --hard HEAD~1" "git push --force origin main" "git push -f" \
	"gh pr create --fill" '$ rm tmp.txt' "cd dist && rm -r out"; do
	next_session
	expect_deny "a code block running '${cmd}' is denied" \
		"$(plan_input "$(with_code "${cmd}")")" forbidden-command
done
for cmd in "trash build" "git switch main" "git stash -u" "git reset HEAD~1" \
	"git push --force-with-lease --force-if-includes origin feat" \
	"git push -u origin feat" "npm run format"; do
	next_session
	expect_silent "a code block running '${cmd}' passes" "$(plan_input "$(with_code "${cmd}")")"
done
next_session
expect_silent "a forbidden command named in prose or inline code passes" \
	"$(plan_input "${GOOD}"$'\n`git checkout` は使わず、rm の代わりに trash を使う。\n')"
next_session
expect_reason "the reason names the alternative to the forbidden command" \
	"$(plan_input "$(with_code "git checkout -b feat")")" "git switch"

# --- where the plan is read from ---

PLANS="${WORK}/plans"
mkdir -p "${PLANS}"
printf '# 計画\n\n## 変更\n\n- a\n' >"${PLANS}/bad.md"
printf '%s' "${GOOD}" >"${PLANS}/good.md"

next_session
expect_deny "the plan file is read when the input has no plan" \
	"$(jq -cn --arg f "${PLANS}/bad.md" --arg cwd "${NOGIT}" --arg sid "${SESSION}" \
		'{session_id: $sid, cwd: $cwd, tool_name: "ExitPlanMode", tool_input: {planFilePath: $f}}')" context
next_session
expect_silent "the inline plan wins over the plan file" \
	"$(jq -cn --arg f "${PLANS}/bad.md" --arg plan "${GOOD}" --arg cwd "${NOGIT}" --arg sid "${SESSION}" \
		'{session_id: $sid, cwd: $cwd, tool_name: "ExitPlanMode", tool_input: {plan: $plan, planFilePath: $f}}')"

# A transcript in which the model wrote good.md, then bad.md, and edited a
# file outside the plans directory last. The hook looks for plans under
# HOME, so HOME is pointed at WORK for these cases.
mkdir -p "${WORK}/.claude"
[[ -e "${WORK}/.claude/plans" ]] || ln -s "${PLANS}" "${WORK}/.claude/plans"
transcript="${WORK}/transcript.jsonl"
{
	for f in "${WORK}/.claude/plans/good.md" "${WORK}/.claude/plans/bad.md" "${WORK}/src/main.sh"; do
		jq -cn --arg f "${f}" '{type: "assistant", message: {content: [
			{type: "tool_use", name: "Write", input: {file_path: $f, content: "x"}}]}}'
	done
	printf '%s\n' 'not json'
} >"${transcript}"
next_session
transcript_input=$(jq -cn --arg t "${transcript}" --arg cwd "${NOGIT}" --arg sid "${SESSION}" \
	'{session_id: $sid, cwd: $cwd, transcript_path: $t, tool_name: "ExitPlanMode", tool_input: {}}')
if [[ -n "${transcript_input}" ]]; then
	OUTPUT=$(printf '%s' "${transcript_input}" | HOME="${WORK}" bash "${HOOK}" 2>&1)
	if [[ "${OUTPUT}" == *"[context]"* ]]; then
		pass
	else
		fail "the last plan written in the transcript is read when the input has neither" "got: ${OUTPUT}"
	fi
else
	fail "the last plan written in the transcript is read when the input has neither" "the case built no input"
fi

# --- branch split table ---

# Branch split tables, and GOOD with one added.
TABLE_OK=$'| ブランチ | 担当範囲 | 分岐元 | 完了条件 |\n| --- | --- | --- | --- |\n| `feat/a` | a を直す | `main` | `npm test` が exit 0 になる |\n| `feat/b` | b を足す | `main` | `npm test` が exit 0 になる |'
TABLE_NO_BASE=$'| ブランチ名 | 担当範囲 | 完了条件 |\n| --- | --- | --- |\n| `feat/a` | a を直す | `npm test` が exit 0 になる |'
with_table() {
	printf '%s\n## ブランチ分割表\n\n%s\n' "${GOOD}" "$1"
}

next_session
expect_silent "a complete table in a branched repository passes" \
	"$(plan_input "$(with_table "${TABLE_OK}")" "${BRANCHED}")"
next_session
expect_deny "a table without the 分岐元 column is denied" \
	"$(plan_input "$(with_table "${TABLE_NO_BASE}")" "${BRANCHED}")" table-columns
expect_deny "a table without the 分岐元 column is denied again" \
	"$(plan_input "$(with_table "${TABLE_NO_BASE}")" "${BRANCHED}")" table-columns
next_session
expect_reason "the reason names the missing column" \
	"$(plan_input "$(with_table "${TABLE_NO_BASE}")" "${BRANCHED}")" "分岐元"
next_session
expect_no_id "a table of other columns is not a branch split table" \
	"$(plan_input "${GOOD}"$'\n| ファイル | 変更 |\n| --- | --- |\n| a.sh | 直す |\n' "${BRANCHED}")" table-columns
next_session
expect_deny "a branch split table in a trunk-based repository is denied" \
	"$(plan_input "$(with_table "${TABLE_OK}")" "${TRUNK}")" trunk-table
expect_deny "a branch split table in a trunk-based repository is denied again" \
	"$(plan_input "$(with_table "${TABLE_OK}")" "${TRUNK}")" trunk-table
next_session
expect_no_id "a table outside a repository is not checked against trunk-based development" \
	"$(plan_input "$(with_table "${TABLE_OK}")" "${NOGIT}")" trunk-table
next_session
expect_deny "trunk-based development is read from AGENTS.md too" \
	"$(mkdir -p "${WORK}/agents/.git/objects" "${WORK}/agents/.git/refs" &&
		printf 'ref: refs/heads/main\n' >"${WORK}/agents/.git/HEAD" &&
		printf 'トランクベース開発で進める。\n' >"${WORK}/agents/AGENTS.md" &&
		plan_input "$(with_table "${TABLE_OK}")" "${WORK}/agents")" trunk-table

# --- checks that can be wrong, denied once per session ---

# expect_once <name> <input> <id>
# Checks that the hook denies the plan for <id>, then lets the same plan
# through when the session sends it again.
expect_once() {
	expect_deny "$1 (first time)" "$2" "$3"
	expect_silent "$1 (sent again)" "$2"
}

next_session
expect_once "a plan without a branch split table in a branched repository" \
	"$(plan_input "${GOOD}" "${BRANCHED}")" no-table
next_session
expect_no_id "a plan without a table outside a repository is not asked for one" \
	"$(plan_input "${GOOD}" "${NOGIT}")" no-table
next_session
expect_no_id "a plan without a table in a trunk-based repository is not asked for one" \
	"$(plan_input "${GOOD}" "${TRUNK}")" no-table

next_session
expect_once "a done condition with no command in the table" \
	"$(plan_input "$(with_table $'| ブランチ | 担当範囲 | 分岐元 | 完了条件 |\n| --- | --- | --- | --- |\n| `feat/a` | a を直す | `main` | 動くこと |')" "${BRANCHED}")" done-condition
next_session
expect_silent "a done condition pointing at the exit status of commands elsewhere passes" \
	"$(plan_input "$(with_table $'| ブランチ | 担当範囲 | 分岐元 | 完了条件 |\n| --- | --- | --- | --- |\n| `feat/a` | a を直す | `main` | 下の「検証」のコマンドがすべて exit 0 になる |')" "${BRANCHED}")"
next_session
expect_once "a trunk-based plan with no done condition" \
	"$(plan_input "${GOOD}" "${TRUNK}")" done-condition
next_session
expect_silent "a trunk-based plan with a done condition naming a command passes" \
	"$(plan_input "${GOOD}"$'\n## 完了条件\n\n`bash test.sh` が exit 0 になる。\n' "${TRUNK}")"
next_session
expect_once "a trunk-based done condition with no command" \
	"$(plan_input "${GOOD}"$'\n## 完了条件\n\nテストが通る。\n' "${TRUNK}")" done-condition

next_session
expect_once "a row branching off another row of the table" \
	"$(plan_input "$(with_table $'| ブランチ | 担当範囲 | 分岐元 | 完了条件 |\n| --- | --- | --- | --- |\n| `feat/a` | a を直す | `main` | `npm test` が exit 0 |\n| `feat/b` | b を足す | `feat/a` | `npm test` が exit 0 |')" "${BRANCHED}")" stacked

next_session
expect_once "a plan leaving TBD in prose" \
	"$(plan_input "${GOOD}"$'\n- 名前は TBD\n')" unresolved
next_session
expect_once "a plan leaving 要検討 in a table cell" \
	"$(plan_input "${GOOD}"$'\n| 項目 | 状態 |\n| --- | --- |\n| 名前 | 要検討 |\n')" unresolved
next_session
expect_silent "TBD in inline code or a code block passes" \
	"$(plan_input "$(with_code "echo TBD")"$'\n`TBD` を grep で探す。\n')"

# A plan both missing its Context and leaving TBD: the warning is given once,
# while the missing section keeps the plan back.
next_session
both=$(plan_input $'# 計画\n\n名前は TBD。\n\n## 検証\n\n確かめる。\n')
expect_deny "a plan with a definite and a warned problem names both (context)" "${both}" context
expect_no_id "the warned problem is not repeated when the plan is sent again" "${both}" unresolved
expect_deny "the definite problem still denies the plan sent again" "${both}" context

# A session ID that cannot be a file name gets no warnings, but the definite
# checks still run.
expect_no_id "a session ID that is not a plain name gets no warnings" \
	"$(plan_input "${GOOD}"$'\n名前は TBD。\n' "${NOGIT}" "../escape")" unresolved
expect_deny "a session ID that is not a plain name still gets the definite checks" \
	"$(plan_input $'# 計画\n\n## 検証\n\n確かめる。\n' "${NOGIT}" "../escape")" context

# --- Markdown the parser must not misread ---

next_session
expect_silent "a ~~~ line inside a backtick fence does not close it" \
	"$(plan_input "${GOOD}"$'\n````md\n~~~\n````\n\nrm は使わない。\n')"
next_session
expect_no_id "a backtick line inside a ~~~ fence does not hide the headings after it" \
	"$(plan_input $'# 計画\n\n## Context\n\n理由。\n\n~~~md\n```bash\n~~~\n\n## 検証\n\n確かめる。\n')" verification
next_session
expect_silent "a diff block is not searched for commands" \
	"$(plan_input "${GOOD}"$'\n```diff\n rm -f a\n-git checkout main\n```\n')"
next_session
expect_silent "a text block holding a table is not searched for commands" \
	"$(plan_input "${GOOD}"$'\n```text\n| rm | trash |\n```\n')"
next_session
expect_deny "a console block is searched for commands" \
	"$(plan_input "${GOOD}"$'\n```console\n$ git clean -fd\n```\n')" forbidden-command
next_session
expect_once "an escaped pipe in a cell does not shift the columns" \
	"$(plan_input "$(with_table $'| ブランチ | 担当範囲 | 分岐元 | 完了条件 |\n| --- | --- | --- | --- |\n| `feat/a` | `x \\| y` を直す | `main` | 動くこと |')" "${BRANCHED}")" done-condition
next_session
expect_once "a branch cell with a note still names the branch" \
	"$(plan_input "$(with_table $'| ブランチ | 担当範囲 | 分岐元 | 完了条件 |\n| --- | --- | --- | --- |\n| `feat/a`（新規） | a | `main` | `npm test` が exit 0 |\n| `feat/b` | b | `feat/a` | `npm test` が exit 0 |')" "${BRANCHED}")" stacked
next_session
expect_silent "a subheading inside the done-condition section stays in it" \
	"$(plan_input "${GOOD}"$'\n## 完了条件\n\n### テスト\n\n`bash test.sh` が exit 0 になる。\n' "${TRUNK}")"

# A project that says it does not use trunk-based development is not one.
NOTRUNK="${WORK}/notrunk"
mkdir -p "${NOTRUNK}/.git/objects" "${NOTRUNK}/.git/refs"
printf 'ref: refs/heads/main\n' >"${NOTRUNK}/.git/HEAD"
printf 'トランクベース開発は採用しない。\n' >"${NOTRUNK}/CLAUDE.md"
next_session
expect_silent "a CLAUDE.md declining trunk-based development keeps the table" \
	"$(plan_input "$(with_table "${TABLE_OK}")" "${NOTRUNK}")"

# --- bash 3.2, which macOS ships at /bin/bash ---

if [[ -x /bin/bash ]] && [[ "$(/bin/bash -c 'echo "${BASH_VERSINFO[0]}"')" -lt 4 ]]; then
	next_session
	OUTPUT=$(plan_input "$(with_code "git checkout main")" | /bin/bash "${HOOK}" 2>&1)
	if [[ "${OUTPUT}" == *"[forbidden-command]"* ]]; then
		pass
	else
		fail "bash 3.2 still finds forbidden commands" "got: ${OUTPUT}"
	fi
fi

# --- files the hook will not read ---

next_session
printf '%s\n' '# 計画' >"${PLANS}/plan.txt"
expect_silent "a plan file that is not Markdown is not read" \
	"$(jq -cn --arg f "${PLANS}/plan.txt" --arg cwd "${NOGIT}" --arg sid "${SESSION}" \
		'{session_id: $sid, cwd: $cwd, tool_name: "ExitPlanMode", tool_input: {planFilePath: $f}}')"
next_session
expect_silent "a plan file path climbing out with .. is not read" \
	"$(jq -cn --arg f "${PLANS}/../plans/bad.md" --arg cwd "${NOGIT}" --arg sid "${SESSION}" \
		'{session_id: $sid, cwd: $cwd, tool_name: "ExitPlanMode", tool_input: {planFilePath: $f}}')"

# A state directory that is a symlink, as another user could plant in a
# shared /tmp, gets no warnings recorded through it.
next_session
mkdir -p "${WORK}/elsewhere"
ln -s "${WORK}/elsewhere" "${WORK}/linked-state"
OUTPUT=$(plan_input "${GOOD}"$'\n名前は TBD。\n' | CLAUDE_PLAN_LINT_STATE_DIR="${WORK}/linked-state" bash "${HOOK}" 2>&1)
if [[ "${OUTPUT}" != *"[unresolved]"* && -z "$(ls -A "${WORK}/elsewhere")" ]]; then
	pass
else
	fail "a symlinked state directory is not used" "got: ${OUTPUT}"
fi

# Without jq the plan cannot be read, and it passes. The hook runs with a
# PATH holding only cat.
no_jq_path="${WORK}/no-jq-bin"
mkdir -p "${no_jq_path}"
ln -s "$(command -v cat)" "${no_jq_path}/"
next_session
OUTPUT=$(plan_input $'# 計画\n' | PATH=${no_jq_path} "${BASH}" "${HOOK}" 2>&1)
RC=$?
if ((RC == 0)) && [[ -z "${OUTPUT}" ]]; then
	pass
else
	fail "without jq the plan passes" "want exit 0 and no output, got exit ${RC}: ${OUTPUT}"
fi

printf '%d passed, %d failed\n' "${PASSED}" "${FAILED}"
((FAILED == 0))
