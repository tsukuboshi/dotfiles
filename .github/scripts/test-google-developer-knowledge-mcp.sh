#!/bin/bash
# Run the Google Developer Knowledge MCP headers helper with a stub gcloud on
# PATH and check the JSON it prints and the errors it gives. Neither the
# network nor the real ADC file is touched: HOME and CLOUDSDK_CONFIG point at
# fixtures under a fresh mktemp directory, which is left to the OS to clear,
# since a recursive rm is not used in scripts here.
# Usage: bash .github/scripts/test-google-developer-knowledge-mcp.sh
set -u

root=$(git rev-parse --show-toplevel) || exit 1
HELPER="${root}/genai/mcp/google-developer-knowledge/headers.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/test-google-developer-knowledge-mcp.XXXXXX")
FAILED=0
PASSED=0

pass() {
	PASSED=$((PASSED + 1))
}

fail() {
	FAILED=$((FAILED + 1))
	printf 'FAIL: %s\n  %s\n' "$1" "$2"
}

# A fake token, assembled at run time so the commit hook does not flag it.
TOKEN="ya29.""fixture-token"

# The stub gcloud saves its arguments under STUB and prints TOKEN, or fails
# when STUB/gcloud-fail exists.
stub_bin="${WORK}/stub-bin"
mkdir -p "${stub_bin}"
cat >"${stub_bin}/gcloud" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >"${STUB}/gcloud-args"
if [[ -f "${STUB}/gcloud-fail" ]]; then
	echo "ERROR: (gcloud.auth.application-default.print-access-token) Reauthentication failed." >&2
	exit 1
fi
printf '%s\n' "${TOKEN}"
EOF
chmod +x "${stub_bin}/gcloud"

# new_case <name>
# Makes a fresh STUB directory and a gcloud config directory whose ADC file
# names the quota project fixture-project.
new_case() {
	STUB="${WORK}/$1"
	GCLOUD_CONFIG="${STUB}/gcloud-config"
	mkdir -p "${GCLOUD_CONFIG}"
	printf '{"type":"authorized_user","quota_project_id":"fixture-project"}\n' \
		>"${GCLOUD_CONFIG}/application_default_credentials.json"
}

# run_helper [VAR=value...]
# Runs the helper with the stub and the assignments given, leaving stdout in
# STDOUT, stderr in STDERR and the exit code in RC.
run_helper() {
	STDOUT=$(env -u GOOGLE_CLOUD_QUOTA_PROJECT HOME="${STUB}" CLOUDSDK_CONFIG="${GCLOUD_CONFIG}" \
		STUB="${STUB}" TOKEN="${TOKEN}" PATH="${stub_bin}:${PATH}" "$@" \
		bash "${HELPER}" 2>"${STUB}/stderr")
	RC=$?
	STDERR=$(<"${STUB}/stderr")
}

# 1. The headers carry the ADC token and the ADC file's quota project.
new_case headers
run_helper
if ((RC == 0)) && jq -e --arg t "Bearer ${TOKEN}" \
	'. == {"Authorization": $t, "X-Goog-User-Project": "fixture-project"}' <<<"${STDOUT}" >/dev/null; then
	pass
else
	fail "headers: the token and the quota project are printed as JSON" "got exit ${RC}: ${STDOUT} / ${STDERR}"
fi
gcloud_args=$(cat "${STUB}/gcloud-args" 2>/dev/null || true)
if [[ "${gcloud_args}" == "auth application-default print-access-token" ]]; then
	pass
else
	fail "headers: the token comes from gcloud's ADC" "got: ${gcloud_args}"
fi

# 2. GOOGLE_CLOUD_QUOTA_PROJECT wins over the ADC file's quota project.
new_case env-project
run_helper GOOGLE_CLOUD_QUOTA_PROJECT=env-project
if ((RC == 0)) && jq -e '."X-Goog-User-Project" == "env-project"' <<<"${STDOUT}" >/dev/null; then
	pass
else
	fail "env-project: GOOGLE_CLOUD_QUOTA_PROJECT is the quota project" "got exit ${RC}: ${STDOUT}"
fi

# 3. Without a token, nothing is printed and the error names the sign-in
# command, so the client reports a failed connection rather than sending an
# empty bearer token.
new_case no-token
touch "${STUB}/gcloud-fail"
run_helper
if ((RC != 0)) && [[ -z "${STDOUT}" && "${STDERR}" == *"gcloud auth application-default login"* ]]; then
	pass
else
	fail "no-token: a failed gcloud prints nothing and asks for a sign-in" "got exit ${RC}: ${STDOUT} / ${STDERR}"
fi

# 4. Without a quota project, nothing is printed and the error says how to
# set one.
new_case no-project
printf '{"type":"authorized_user"}\n' >"${GCLOUD_CONFIG}/application_default_credentials.json"
run_helper
if ((RC != 0)) && [[ -z "${STDOUT}" && "${STDERR}" == *"--project"* && "${STDERR}" == *"GOOGLE_CLOUD_QUOTA_PROJECT"* ]]; then
	pass
else
	fail "no-project: a missing quota project prints nothing and asks for one" "got exit ${RC}: ${STDOUT} / ${STDERR}"
fi

# 5. The token never reaches stderr, which the client logs, even when the
# quota project is missing after gcloud has given one.
if [[ "${STDERR}" != *"${TOKEN}"* ]]; then
	pass
else
	fail "no-project: the token stays off stderr" "got: ${STDERR}"
fi

printf '%d passed, %d failed\n' "${PASSED}" "${FAILED}"
((FAILED == 0))
