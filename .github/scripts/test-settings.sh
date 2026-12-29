#!/bin/bash
# Check that the agent settings parse and that every script they call exists.
# A settings.json that fails to parse turns off every hook in it, and a hook
# whose script was renamed fails on each tool call, and neither shows up in
# the lint job, which only formats these files.
# Usage: bash .github/scripts/test-settings.sh
set -u

root=$(git rev-parse --show-toplevel) || exit 1
cd "${root}" || exit 1
FAILED=0
PASSED=0

pass() {
	PASSED=$((PASSED + 1))
}

fail() {
	FAILED=$((FAILED + 1))
	printf 'FAIL: %s\n  %s\n' "$1" "$2"
}

# devcontainer.json is JSONC, which the Dev Containers CLI reads with its
# comments, so jq cannot parse it.
while IFS= read -r -d '' file; do
	[[ "${file}" == .devcontainer/devcontainer.json ]] && continue
	if output=$(jq empty "${file}" 2>&1); then
		pass
	else
		fail "${file} parses as JSON" "${output}"
	fi
done < <(git ls-files -z '*.json' || true)

# The agents run hooks as ~/dotfiles/<path>, where the repository is cloned.
# A path may also be a directory, such as one the sandbox denies writes to.
CONFIGS=(genai/settings.json genai/kiro_default.json genai/config.toml)
for config in "${CONFIGS[@]}"; do
	refs=0
	while IFS= read -r ref; do
		refs=$((refs + 1))
		path=${ref#\~/dotfiles/}
		if [[ -e "${path}" ]]; then
			pass
		else
			fail "${config} calls ${ref}" "${path} is not in the repository"
		fi
	done < <(grep -oE '[~]/dotfiles/[^"'\'' ]+' "${config}" || true)
	# Each config runs hooks, so finding none means the paths are written
	# some other way and went unchecked.
	((refs > 0)) || fail "${config} calls scripts as ~/dotfiles/<path>" "no such reference found"
done

# toast-notify.sh notifies a question or a plan only when it runs before
# those tools, which nothing else would catch going missing.
if jq -e '.hooks.PreToolUse[] | select(.matcher == "AskUserQuestion|ExitPlanMode")
  | .hooks[] | select(.command == "bash ~/dotfiles/genai/hooks/toast-notify.sh")' \
	genai/settings.json >/dev/null 2>&1; then
	pass
else
	fail "genai/settings.json runs toast-notify.sh before AskUserQuestion and ExitPlanMode" "no such PreToolUse hook"
fi

# plan-lint.sh turns a plan back before the user is asked to approve it, which
# nothing else would catch going missing.
if jq -e '.hooks.PreToolUse[] | select(.matcher == "ExitPlanMode")
  | .hooks[] | select(.command == "bash ~/dotfiles/genai/hooks/plan-lint.sh")' \
	genai/settings.json >/dev/null 2>&1; then
	pass
else
	fail "genai/settings.json runs plan-lint.sh before ExitPlanMode" "no such PreToolUse hook"
fi

# toast-notify.sh notifies a permission dialog from the PermissionRequest
# hook, since the Notification hook did not fire for a dialog that a
# PreToolUse hook asked for in auto mode.
if jq -e '.hooks.PermissionRequest[] | select(.matcher == "*")
  | .hooks[] | select(.command == "bash ~/dotfiles/genai/hooks/toast-notify.sh")' \
	genai/settings.json >/dev/null 2>&1; then
	pass
else
	fail "genai/settings.json runs toast-notify.sh on PermissionRequest" "no such PermissionRequest hook"
fi

# git-branch-guard.sh is what makes a force deletion of a branch prompt the
# user in auto mode, where the ask rule alone goes to the classifier.
if jq -e '.hooks.PreToolUse[] | select(.matcher == "Bash")
  | .hooks[] | select(.command == "bash ~/dotfiles/genai/hooks/git-branch-guard.sh")' \
	genai/settings.json >/dev/null 2>&1; then
	pass
else
	fail "genai/settings.json runs git-branch-guard.sh before Bash" "no such PreToolUse hook"
fi

# dep-cooldown-guard.sh is what makes Claude look up current versions before
# it creates a file that pins dependencies.
if jq -e '.hooks.PreToolUse[] | select(.matcher == "Write")
  | .hooks[] | select(.command == "bash ~/dotfiles/genai/hooks/dep-cooldown-guard.sh")' \
	genai/settings.json >/dev/null 2>&1; then
	pass
else
	fail "genai/settings.json runs dep-cooldown-guard.sh before Write" "no such PreToolUse hook"
fi

# analyze-activity reaches ActivityWatch on localhost, which the sandbox
# blocks, so its fetch script is left out of the sandbox, under the path
# genai/setup.sh links the skill to. The entry has to name the script where it
# lives, or the skill fails to connect. The sandbox keeps .git/worktrees
# read-only apart from the session's own worktrees, and allowWrite cannot
# reopen it, so git worktree is left out too, letting a session remove the
# worktrees that earlier sessions and subagents left behind.
skill_dir=genai/skills/analyze-activity/scripts
skill_script="${skill_dir}/fetch_activity.sh"
if [[ -f "${skill_script}" ]] && jq -e --arg entry "bash ~/.claude/skills/${skill_script#genai/skills/} *" \
	'.sandbox.excludedCommands == [$entry, "git worktree *"]' genai/settings.json >/dev/null 2>&1; then
	pass
else
	fail "genai/settings.json excludes only the analyze-activity fetch script and git worktree from the sandbox" \
		"$(jq -c '.sandbox.excludedCommands' genai/settings.json 2>&1 || true)"
fi

# genai/skills is writable from a sandboxed command run in dotfiles, so the
# directory of that script is denied to writes; otherwise a sandboxed command
# could rewrite the script and have it run outside the sandbox.
if jq -e --arg dir "${skill_dir}" '.sandbox.filesystem.denyWrite == ["~/dotfiles/" + $dir]' \
	genai/settings.json >/dev/null 2>&1; then
	pass
else
	fail "genai/settings.json denies writes to the directory of the excluded script" \
		"$(jq -c '.sandbox.filesystem.denyWrite' genai/settings.json 2>&1 || true)"
fi

# A new Mac copies genai/settings.local.example.json to the untracked
# genai/settings.local.json that claude-exec loads, so the sample must parse
# and keep the sandbox keys that genai/settings.json leaves out, without the
# escape hatches a copy would carry over: retries through dangerouslyDisableSandbox,
# commands run unsandboxed, and broad hosts such as github.com that can take
# whatever a command reads.
if output=$(jq -e '.sandbox.allowUnsandboxedCommands == false
	and (.sandbox | has("excludedCommands") | not)
	and ([.sandbox.network.allowedDomains[]? | select(test("github\\.com$"))] | length == 0)' \
	genai/settings.local.example.json 2>&1); then
	pass
else
	fail "genai/settings.local.example.json keeps a strict sandbox block" "${output:-no such file}"
fi

# Antigravity CLI settings are linked to ~/.gemini/antigravity-cli/settings.json.
# Keep the official schema, terminal sandbox, and core destructive-command guards.
if output=$(jq -e '."$schema" == "https://antigravity.google/schemas/v1/settings.json"
	and .enableTerminalSandbox == true
	and ([.permissions.deny[]? | select(. == "command(rm)")] | length == 1)
	and ([.permissions.ask[]? | select(. == "command(git push)")] | length == 1)
	and ([.permissions.ask[]? | select(. == "command(git branch -D)")] | length == 1)' \
	genai/agy_settings.json 2>&1); then
	pass
else
	fail "genai/agy_settings.json keeps schema, sandbox, and safety rules" "${output:-no such file}"
fi

printf '%d passed, %d failed\n' "${PASSED}" "${FAILED}"
((FAILED == 0))
