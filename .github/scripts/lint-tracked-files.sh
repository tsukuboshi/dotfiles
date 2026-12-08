#!/bin/bash
# Run the post-edit hook's formatters and linters over every tracked file.
# The hook only sees the files an agent edits, so CI runs this to catch files
# edited by hand. Formatters rewrite files in place, and the closing git diff
# reports what they changed, so run it on a clean working tree.
# Usage: bash .github/scripts/lint-tracked-files.sh
set -u

root=$(git rev-parse --show-toplevel) || exit 1
cd "${root}" || exit 1
hook="${root}/genai/hooks/post-edit-fmt.sh"

status=0
while IFS= read -r -d '' file; do
	input=$(jq -n --arg f "${root}/${file}" '{tool_name: "Edit", tool_input: {file_path: $f}}')
	output=$(bash "${hook}" <<<"${input}" 2>&1)
	rc=$?
	if ((rc != 0)); then
		printf '== %s (exit %d)\n%s\n' "${file}" "${rc}" "${output}"
		status=1
	fi
done < <(git ls-files -z || true)

if ! git diff --exit-code --stat; then
	echo "lint-tracked-files: the formatters rewrote the files above; run them locally and commit the result"
	status=1
fi
exit "${status}"
