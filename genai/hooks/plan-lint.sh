#!/bin/bash
# PreToolUse hook (ExitPlanMode): check a plan against genai/rules/common.md
# before the user is asked to approve it, and turn it back to the model with
# the reasons when it falls short.
#
# Only the checks a script can settle are made here; whether the design is
# right is left to the user. A plan that cannot be read passes, since a
# missing check should not hold up the approval.
#
# A check is either definite, denying the plan until it is fixed, or a
# warning that can be wrong for some plans (a blog post needs no branch split
# table), which denies a session's plan once and then lets it through, so
# the model thinks again before the user is asked but is never stuck.

# deny <reason>
deny() {
	jq -cn --arg r "plan-lint: $1" '{hookSpecificOutput: {
		hookEventName: "PreToolUse",
		permissionDecision: "deny",
		permissionDecisionReason: $r
	}}'
	exit 0
}

command -v jq >/dev/null 2>&1 || exit 0

INPUT=$(cat)
# One jq call reads the fields that fit on a line; the plan itself is
# multi-line, so it is read on its own below.
{
	IFS= read -r TOOL_NAME
	IFS= read -r SESSION_ID
	IFS= read -r CWD
	IFS= read -r PLAN_FILE
	IFS= read -r TRANSCRIPT
} < <(jq -r '(.tool_name // ""), (.session_id // ""), (.cwd // ""),
	(.tool_input.planFilePath // ""), (.transcript_path // "")' <<<"${INPUT}" 2>/dev/null || true)
[[ "${TOOL_NAME}" == "ExitPlanMode" ]] || exit 0

# The plan comes inline in the input, or else from the file the input names.
# Claude Code has sent ExitPlanMode with neither, so the last plan file the
# session wrote is taken from the transcript as a last resort.
PLAN=$(jq -r '.tool_input.plan // empty' <<<"${INPUT}" 2>/dev/null)
if [[ -z "${PLAN}" && -z "${PLAN_FILE}" && -f "${TRANSCRIPT}" ]]; then
	PLAN_FILE=$(jq -nRr --arg dir "${HOME}/.claude/plans/" 'last(inputs | fromjson?
		| select(.type == "assistant") | .message.content[]?
		| select(.type == "tool_use" and (.name == "Write" or .name == "Edit"))
		| .input.file_path // empty | select(startswith($dir))) // empty' \
		"${TRANSCRIPT}" 2>/dev/null)
fi
# The path comes from the model, and parts of the file reach the deny reason,
# so only a Markdown file of plan size, named without "..", is read.
if [[ -z "${PLAN}" && "${PLAN_FILE}" == *.md && "${PLAN_FILE}" != *"/../"* && -f "${PLAN_FILE}" ]]; then
	size=$(wc -c <"${PLAN_FILE}" 2>/dev/null) || size=0
	((size <= 1048576)) && PLAN=$(<"${PLAN_FILE}")
fi
[[ -n "${PLAN}" ]] || exit 0

# The plan read as Markdown, one record per line, tab-separated:
#   H <heading>          a heading outside code blocks
#   P <text>             a line outside code blocks, inline code removed
#   D <text>             a line about the done condition: one holding 完了条件,
#                        or any line of a section headed 完了条件
#   F <command> <text>   a command in a code block that the rules forbid
#   T <missing columns>  the header of a branch split table, with the
#                        columns it lacks joined by "、" (or "-")
#   R <branch> <base> <done>  a row of that table ("-" for a missing cell);
#                        the branch and base are the first inline code of
#                        their cells without the backticks, when there is one
# Only shell code blocks (no language, or bash, sh, shell, console, zsh) are
# searched for commands, since prose names a forbidden command to say it is
# not used, and a diff or a table in a text block is no command. A line is
# split at && || ; and | so a command later in a chain is found too. A fence
# closes only on a line of its own character at least as long as it, as in
# CommonMark, so a ~~~ inside a ``` block stays code. A table is a branch
# split table when its header names ブランチ and either 分岐元 or 完了条件.
# The program sticks to POSIX awk, which BSD awk, gawk and mawk all read.
# shellcheck disable=SC2016 # awk program, not a shell string
PARSED=$(awk '
	function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
	function cells(line, out,   n, i) {
		line = trim(line)
		sub(/^\|/, "", line)
		sub(/\|$/, "", line)
		gsub(/\\\|/, "\001", line)
		n = split(line, out, "|")
		for (i = 1; i <= n; i++) { gsub(/\001/, "|", out[i]); out[i] = trim(out[i]) }
		return n
	}
	function cell(i) { return (i && row[i] != "") ? row[i] : "-" }
	function name(s) { return match(s, /`[^`]+`/) ? substr(s, RSTART + 1, RLENGTH - 2) : s }
	# fence_run(line): the run of ``` or ~~~ the line opens with, or "".
	function fence_run(line,   c, n) {
		sub(/^[ \t]+/, "", line)
		c = substr(line, 1, 1)
		if (c != "`" && c != "~") return ""
		n = 0
		while (substr(line, n + 1, 1) == c) n++
		return n >= 3 ? substr(line, 1, n) : ""
	}
	function forbidden(cmd,   w) {
		if (cmd ~ /^rm( |$)/) return "rm"
		if (cmd ~ /^git (checkout|restore|clean)( |$)/) { split(cmd, w, " "); return "git " w[2] }
		if (cmd ~ /^git reset( .*)? --hard( |$)/) return "git reset --hard"
		if (cmd ~ /^git push( .*)? (--force|-f)( |$)/) return "git push --force"
		if (cmd ~ /^gh [a-z]/) return "gh"
		return ""
	}
	!fence && (run = fence_run($0)) != "" {
		fence = run
		lang = $0
		sub(/^[ \t]*[`~]+[ \t]*/, "", lang)
		sub(/[ \t{].*/, "", lang)
		lang = tolower(lang)
		shell = (lang == "" || lang ~ /^(bash|sh|shell|console|zsh)$/)
		next
	}
	fence {
		run = fence_run($0)
		rest = $0
		sub(/^[ \t]*[`~]+/, "", rest)
		if (run != "" && substr(run, 1, 1) == substr(fence, 1, 1) &&
			length(run) >= length(fence) && trim(rest) == "") {
			fence = ""
			next
		}
		# A command in a code block of the done-condition section names a
		# command as much as inline code does.
		if (in_done) print "D\t`" $0 "`"
		if (!shell) next
		n = split($0, segs, /&&|\|\||;|\|/)
		for (i = 1; i <= n; i++) {
			cmd = segs[i]
			sub(/^[ \t]*(\$[ \t]+)?/, "", cmd)
			sub(/[ \t]+$/, "", cmd)
			key = forbidden(cmd)
			if (key != "" && !reported[key]++) print "F\t" key "\t" cmd
		}
		next
	}
	{
		prose = $0
		gsub(/`[^`]*`/, "", prose)
		print "P\t" prose
	}
	/^#+[ \t]/ {
		match($0, /^#+/)
		# A subheading of the done-condition section stays in it.
		if (!(in_done && RLENGTH > done_level)) {
			in_done = ($0 ~ /完了条件/)
			done_level = RLENGTH
		}
		sub(/^#+[ \t]+/, "")
		print "H\t" $0
		in_table = 0
		next
	}
	in_done || /完了条件/ { print "D\t" $0 }
	/^[ \t]*\|/ {
		if (!in_table) {
			in_table = 1
			branch_table = 0
			n = cells($0, head)
			if ($0 ~ /ブランチ/ && $0 ~ /分岐元|完了条件/) {
				branch_table = 1
				cb = cs = cr = cd = 0
				for (i = 1; i <= n; i++) {
					if (head[i] ~ /分岐元/) cr = i
					else if (head[i] ~ /完了条件/) cd = i
					else if (head[i] ~ /担当範囲/) cs = i
					else if (head[i] ~ /ブランチ/) cb = i
				}
				missing = ""
				if (!cb) missing = missing "、ブランチ名"
				if (!cs) missing = missing "、担当範囲"
				if (!cr) missing = missing "、分岐元"
				if (!cd) missing = missing "、完了条件"
				sub(/^、/, "", missing)
				print "T\t" (missing == "" ? "-" : missing)
			}
		} else if (branch_table && $0 !~ /^[ \t]*\|[ \t:|-]*$/) {
			delete row
			cells($0, row)
			print "R\t" name(cell(cb)) "\t" name(cell(cr)) "\t" cell(cd)
		}
		next
	}
	{ in_table = 0 }
' <<<"${PLAN}")

# records <kind>: the fields after the kind of each record of that kind.
records() {
	awk -F'\t' -v k="$1" '$1 == k { sub(/^[^\t]*\t/, ""); print }' <<<"${PARSED}"
}

# The repository the session works in, and whether it commits straight to
# its default branch, which genai/rules/common.md reads from the project's
# CLAUDE.md or AGENTS.md. A line that turns trunk-based development down
# does not count.
REPO=""
TRUNK=0
if [[ -d "${CWD}" ]] && REPO=$(git -C "${CWD}" rev-parse --show-toplevel 2>/dev/null); then
	for doc in "${REPO}/CLAUDE.md" "${REPO}/AGENTS.md" "${REPO}/.claude/CLAUDE.md"; do
		[[ -f "${doc}" ]] || continue
		if awk '/トランクベース開発/ && !/しない|しません|ではない|不採用|使わない|採用せず/ { found = 1 }
			END { exit !found }' "${doc}"; then
			TRUNK=1
		fi
	done
else
	REPO=""
fi

# The warnings a session has been given, one ID per line, in a directory
# picked the way genai/statusline/state-path.sh picks the agent state's. A
# session ID that is not a plain name cannot be a file name, and its plans
# get no warnings, since without a record each warning would deny the plan
# for good. The directory must be the user's own and no symlink, since the
# /tmp fallback is shared with other users.
STATE_FILE=""
WARNED=""
if [[ "${SESSION_ID}" =~ ^[A-Za-z0-9_-]+$ ]]; then
	state_dir="${CLAUDE_PLAN_LINT_STATE_DIR:-${TMPDIR:-/tmp}/claude-plan-lint-${UID}}"
	[[ -d "${state_dir}" ]] || mkdir -m 700 "${state_dir}" 2>/dev/null
	if [[ -d "${state_dir}" && ! -L "${state_dir}" && -O "${state_dir}" &&
		! -L "${state_dir}/${SESSION_ID}" ]]; then
		STATE_FILE="${state_dir}/${SESSION_ID}"
		[[ -f "${STATE_FILE}" ]] && WARNED=$(<"${STATE_FILE}")
	fi
fi

FINDINGS=()
NEW_WARNINGS=()

# finding <id> <message>: a definite problem, reported every time.
finding() {
	FINDINGS+=("[$1] $2")
}

# warning <id> <message>: a problem that may not apply, reported once per
# session.
warning() {
	[[ -n "${STATE_FILE}" ]] || return 0
	grep -qxF "$1" <<<"${WARNED}" && return 0
	NEW_WARNINGS+=("$1")
	FINDINGS+=("[$1] $2（当てはまらなければ、直さずに ExitPlanMode を呼び直せば通る）")
}

headings=$(records H)
grep -qiE 'context|背景|コンテキスト' <<<"${headings}" ||
	finding context "冒頭に Context 節（なぜこの変更をするのか）を書く"
grep -qiE '検証|verification|確認方法|テスト' <<<"${headings}" ||
	finding verification "検証節（変更をどう確かめるか）を書く"

# The alternatives are those of the table in genai/rules/common.md. The
# parser reports each command once, so no associative array is needed, which
# the bash 3.2 at /bin/bash lacks.
while IFS=$'\t' read -r key text; do
	[[ -n "${key}" ]] || continue
	case "${key}" in
	rm) alt="trash" ;;
	"git checkout") alt="git switch（ブランチ切替）か git stash（変更退避）" ;;
	"git restore") alt="git stash" ;;
	"git clean") alt="git stash -u" ;;
	"git reset --hard") alt="--hard なしの git reset と git stash" ;;
	"git push --force") alt="git push --force-with-lease --force-if-includes（実行はユーザーに依頼する）" ;;
	gh) alt="create-commit / open-issue / open-pr / read-* などのスキル" ;;
	*) alt="" ;;
	esac
	finding forbidden-command "\`${key}\` は使わず ${alt} を使う（該当: ${text}）"
done < <(records F || true)

HAS_TABLE=0
while IFS= read -r missing; do
	[[ -n "${missing}" ]] || continue
	HAS_TABLE=1
	[[ "${missing}" == "-" ]] ||
		finding table-columns "ブランチ分割表に ${missing} の列を足す（列はブランチ名・担当範囲・分岐元・完了条件）"
done < <(records T || true)

if ((TRUNK && HAS_TABLE)); then
	finding trunk-table "このリポジトリはトランクベース開発のため、ブランチ分割表を消し、完了条件だけを宣言する"
fi

if ((HAS_TABLE)); then
	rows=$(records R)
	# A done cell can be judged from output when it holds inline code (a
	# command) or an exit status, as in "the commands under 検証 exit 0".
	no_command=$(awk -F'\t' '$3 !~ /`|exit [0-9]/ { print $1 }' <<<"${rows}")
	if [[ -n "${no_command}" ]]; then
		warning done-condition "完了条件を、出力から達成を判定できるコマンド付きで書く（例: \`npm test\` が exit 0 になる）。対象: ${no_command//$'\n'/, }"
	fi
	# A row whose base is another row's branch stacks the two.
	stacked=$(awk -F'\t' '{ b = $1; gsub(/`/, "", b); branch[NR] = b; base[NR] = $2; gsub(/`/, "", base[NR]) }
		END { for (i = 1; i <= NR; i++) for (j = 1; j <= NR; j++)
			if (i != j && base[i] == branch[j] && base[i] != "-") print branch[i] " ← " branch[j] }' <<<"${rows}")
	if [[ -n "${stacked}" ]]; then
		warning stacked "Stacked PR はユーザーが明示して頼んだときだけ組む。頼まれていなければ、前提となる変更は 1 行（1 ブランチ・1 PR）にまとめ、コミットで分ける。対象: ${stacked//$'\n'/, }"
	fi
elif ((TRUNK)); then
	done_lines=$(records D)
	if ! grep -qE '`|exit [0-9]' <<<"${done_lines}"; then
		warning done-condition "トランクベース開発でも完了条件を、出力から達成を判定できるコマンド付きで宣言する（例: \`npm test\` が exit 0 になる）"
	fi
elif [[ -n "${REPO}" ]]; then
	warning no-table "ブランチ分割表（ブランチ名・担当範囲・分岐元・完了条件）を書く。1 ブランチで足りる作業も 1 行で書く。コードを変えない作業なら不要"
fi

prose=$(records P)
unresolved=$(awk '{
	while (match($0, /TBD|未決|未定|要検討|要確認/)) {
		w = substr($0, RSTART, RLENGTH)
		if (!seen[w]++) print w
		$0 = substr($0, RSTART + RLENGTH)
	}
}' <<<"${prose}")
if [[ -n "${unresolved}" ]]; then
	warning unresolved "未決の論点（${unresolved//$'\n'/、}）は AskUserQuestion で 1 つずつ聞き、答えを反映してから承認を求める"
fi

((${#FINDINGS[@]} == 0)) && exit 0

if ((${#NEW_WARNINGS[@]})); then
	printf '%s\n' "${NEW_WARNINGS[@]}" >>"${STATE_FILE}" 2>/dev/null
fi
reason=$(printf '%s\n' "直してから ExitPlanMode を呼び直す" "${FINDINGS[@]}")
deny "${reason}"
