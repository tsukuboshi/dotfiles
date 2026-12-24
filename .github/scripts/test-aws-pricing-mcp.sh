#!/bin/bash
# Feed fixture credential files to the AWS Pricing MCP server's
# credential_process and check the JSON it prints, then start the launcher
# with a stub uvx and check the config and environment it hands over.
# SSO_PROFILE always points at a fixture, so the file /auth-aws writes is
# never read, and getconf DARWIN_USER_TEMP_DIR, missing on Linux, is not run.
# Fixtures are written under a fresh mktemp directory, which is left to the
# OS to clear, since a recursive rm is not used in scripts here.
# Usage: bash .github/scripts/test-aws-pricing-mcp.sh
set -u

root=$(git rev-parse --show-toplevel) || exit 1
MCP_DIR="${root}/genai/mcp/aws-pricing"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/test-aws-pricing-mcp.XXXXXX")
FAILED=0
PASSED=0

pass() {
	PASSED=$((PASSED + 1))
}

fail() {
	FAILED=$((FAILED + 1))
	printf 'FAIL: %s\n  %s\n' "$1" "$2"
}

# Fake values, assembled at run time so the commit hook does not flag them.
KEY_ID="ASIA""FIXTUREKEYID0001"
SECRET="fixture-secret""-value-0001"
TOKEN="fixture-session""-token-0001"
EXPIRATION="2026-12-10T12:34:56+00:00"

# write_profile <file> [skip-var]
# Writes a credentials file like the one /auth-aws writes, leaving out the
# line of skip-var when it is given.
write_profile() {
	local file=$1 skip=${2:-} name value
	: >"${file}"
	for name in AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN; do
		[[ "${name}" == "${skip}" ]] && continue
		case "${name}" in
		AWS_ACCESS_KEY_ID) value=${KEY_ID} ;;
		AWS_SECRET_ACCESS_KEY) value=${SECRET} ;;
		*) value=${TOKEN} ;;
		esac
		printf 'export %s=%s\n' "${name}" "${value}" >>"${file}"
	done
	printf 'export AWS_REGION=ap-northeast-1\nexport AWS_PROFILE_DISPLAY=fixture\n' >>"${file}"
}

# credential_process <profile-file> [VAR=value...]
# Runs credential-process.sh with SSO_PROFILE set to the file and the
# assignments given, leaving stdout in STDOUT, stderr in STDERR and the exit
# code in RC.
credential_process() {
	local file=$1
	shift
	STDOUT=$(env -u AWS_ACCESS_KEY_ID -u AWS_SECRET_ACCESS_KEY -u AWS_SESSION_TOKEN \
		-u AWS_CREDENTIAL_EXPIRATION SSO_PROFILE="${file}" "$@" \
		bash "${MCP_DIR}/credential-process.sh" 2>"${WORK}/stderr")
	RC=$?
	STDERR=$(<"${WORK}/stderr")
}

# expect_no_secret <name>
# Checks that no fake secret value appears on STDERR.
expect_no_secret() {
	if [[ "${STDERR}" != *"${SECRET}"* && "${STDERR}" != *"${TOKEN}"* && "${STDERR}" != *"${KEY_ID}"* ]]; then
		pass
	else
		fail "$1" "stderr: ${STDERR}"
	fi
}

# credential-process.sh
credential_process "${WORK}/missing"
if ((RC == 1)) && [[ -z "${STDOUT}" && "${STDERR}" == *"/auth-aws"* ]]; then
	pass
else
	fail "credential-process: a missing file asks for /auth-aws" "got exit ${RC}: ${STDOUT} / ${STDERR}"
fi

write_profile "${WORK}/full"
credential_process "${WORK}/full"
if ((RC == 0)) && jq -e --arg k "${KEY_ID}" --arg s "${SECRET}" --arg t "${TOKEN}" '
	.Version == 1 and .AccessKeyId == $k and .SecretAccessKey == $s
	and .SessionToken == $t and (has("Expiration") | not)' <<<"${STDOUT}" >/dev/null; then
	pass
else
	fail "credential-process: a file without an expiration gives the keys and no Expiration" "got exit ${RC}: ${STDERR}"
fi

cp "${WORK}/full" "${WORK}/expiring"
printf 'export AWS_CREDENTIAL_EXPIRATION=%s\n' "${EXPIRATION}" >>"${WORK}/expiring"
credential_process "${WORK}/expiring"
if ((RC == 0)) && jq -e --arg e "${EXPIRATION}" '.Expiration == $e' <<<"${STDOUT}" >/dev/null; then
	pass
else
	fail "credential-process: AWS_CREDENTIAL_EXPIRATION becomes Expiration" "got exit ${RC}: ${STDERR}"
fi

# Quotes and backslashes in a value come through escaped, not spliced into
# the JSON.
printf '%s\n' "export AWS_ACCESS_KEY_ID=${KEY_ID}" \
	"export AWS_SECRET_ACCESS_KEY='a\"b\\c/+='" \
	"export AWS_SESSION_TOKEN=${TOKEN}" >"${WORK}/special"
credential_process "${WORK}/special"
if ((RC == 0)) && jq -e '.SecretAccessKey == "a\"b\\c/+="' <<<"${STDOUT}" >/dev/null; then
	pass
else
	fail "credential-process: quotes and backslashes in a value are escaped in the JSON" "got exit ${RC}: ${STDOUT} ${STDERR}"
fi

write_profile "${WORK}/no-token" AWS_SESSION_TOKEN
credential_process "${WORK}/no-token"
if ((RC == 1)) && [[ -z "${STDOUT}" && "${STDERR}" == *"AWS_SESSION_TOKEN"* && "${STDERR}" != *"AWS_ACCESS_KEY_ID"* ]]; then
	pass
else
	fail "credential-process: a missing session token fails and is named" "got exit ${RC}: ${STDOUT} / ${STDERR}"
fi
expect_no_secret "credential-process: a missing session token leaves the other values off stderr"

# Credentials in the environment the server was started with stand in for
# none of the missing ones.
write_profile "${WORK}/no-secret" AWS_SECRET_ACCESS_KEY
credential_process "${WORK}/no-secret" AWS_SECRET_ACCESS_KEY="${SECRET}"
if ((RC == 1)) && [[ -z "${STDOUT}" && "${STDERR}" == *"AWS_SECRET_ACCESS_KEY"* ]]; then
	pass
else
	fail "credential-process: an inherited secret key does not fill in for the file's" "got exit ${RC}: ${STDOUT} / ${STDERR}"
fi
expect_no_secret "credential-process: an inherited secret key stays off stderr"

credential_process "${WORK}/full" AWS_CREDENTIAL_EXPIRATION="${EXPIRATION}"
if ((RC == 0)) && jq -e 'has("Expiration") | not' <<<"${STDOUT}" >/dev/null; then
	pass
else
	fail "credential-process: an inherited expiration is not reported" "got exit ${RC}: ${STDOUT}"
fi

# start.sh
# A stub uvx records its arguments, the environment it was given and the
# config file it was pointed at, instead of starting the server.
stub_bin="${WORK}/stub-bin"
mkdir -p "${stub_bin}"
cat >"${stub_bin}/uvx" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >"${STUB_OUT}/args"
env >"${STUB_OUT}/env"
cp "${AWS_CONFIG_FILE}" "${STUB_OUT}/config"
EOF
chmod +x "${stub_bin}/uvx"

# A directory with a space checks that the path in the config is quoted.
temp_dir="${WORK}/user temp/"
STUB_OUT="${WORK}/stub-out"
mkdir -p "${temp_dir}" "${STUB_OUT}"
OUTPUT=$(env AWS_PRICING_MCP_TMPDIR="${temp_dir}" STUB_OUT="${STUB_OUT}" PATH="${stub_bin}:${PATH}" \
	AWS_PROFILE=leaked AWS_ACCESS_KEY_ID="${KEY_ID}" AWS_SECRET_ACCESS_KEY="${SECRET}" AWS_SESSION_TOKEN="${TOKEN}" \
	bash "${MCP_DIR}/start.sh" 2>&1)
RC=$?
config="${temp_dir}aws-pricing-mcp.config"
want_config=$(printf '[default]\ncredential_process = "%s/credential-process.sh"' "${MCP_DIR}")
if ((RC == 0)) && [[ -f "${config}" && "$(<"${config}")" == "${want_config}" ]]; then
	pass
else
	fail "start: the config runs credential-process.sh by its absolute path" "got exit ${RC}: ${OUTPUT}"
fi

mode=$(stat -c '%a' "${config}" 2>/dev/null || stat -f '%Lp' "${config}" 2>/dev/null)
if [[ "${mode}" == "600" ]]; then
	pass
else
	fail "start: the config is readable by its owner only" "got mode ${mode}"
fi

stub_args=$(cat "${STUB_OUT}/args" 2>/dev/null || true)
if [[ "${stub_args}" == "--exclude-newer 2026-12-04T00:00:00Z awslabs.aws-pricing-mcp-server==1.1.3" ]]; then
	pass
else
	fail "start: uvx starts the Pricing MCP server" "got args: ${stub_args}"
fi

stub_env=$'\n'$(cat "${STUB_OUT}/env" 2>/dev/null || true)$'\n'
aws_env=$(grep -e '^AWS_CONFIG_FILE=' -e '^AWS_SHARED_CREDENTIALS_FILE=' -e '^AWS_REGION=' <<<"${stub_env}" || true)
if [[ "${stub_env}" == *$'\n'"AWS_CONFIG_FILE=${config}"$'\n'* &&
	"${stub_env}" == *$'\n'"AWS_SHARED_CREDENTIALS_FILE=/dev/null"$'\n'* &&
	"${stub_env}" == *$'\n'"AWS_REGION=us-east-1"$'\n'* ]]; then
	pass
else
	fail "start: the server gets the config, no shared credentials and us-east-1" "got: ${aws_env}"
fi

if [[ -f "${STUB_OUT}/env" ]] && ! grep -q -e '^AWS_PROFILE=' -e '^AWS_ACCESS_KEY_ID=' -e '^AWS_SECRET_ACCESS_KEY=' -e '^AWS_SESSION_TOKEN=' "${STUB_OUT}/env"; then
	pass
else
	fail "start: inherited credentials and profile are dropped" "the stub saw them, or did not run"
fi

printf '%d passed, %d failed\n' "${PASSED}" "${FAILED}"
((FAILED == 0))
