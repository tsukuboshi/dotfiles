#!/bin/bash
# Feed fixture credential files to the AWS Pricing MCP server's
# credential_process and check the JSON it prints, then run it the way the
# AWS config file in genai/mcp/aws-pricing names it.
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

# config
# The server starts as the Team organization's allowlist names it, with no
# launcher, so this AWS config file is the only part of it in the repo.
# python3 reads credential_process the way botocore does, splitting it with
# shlex and running it without a shell, from a HOME whose dotfiles is this
# checkout.
home="${WORK}/home"
mkdir -p "${home}"
ln -s "${root}" "${home}/dotfiles"
# The real interpreter, since a mise shim would look for its config in HOME.
python=$(python3 -I -c "import sys; print(sys.executable)")
# run_config_process [profile]
# Runs the credential_process of the profile (aws-pricing-mcp by default)
# in the config, leaving stdout in STDOUT, stderr in STDERR and the exit
# code in RC.
run_config_process() {
	STDOUT=$(env -u AWS_ACCESS_KEY_ID -u AWS_SECRET_ACCESS_KEY -u AWS_SESSION_TOKEN \
		-u AWS_CREDENTIAL_EXPIRATION HOME="${home}" SSO_PROFILE="${WORK}/full" \
		"${python}" -I -c '
import configparser, shlex, subprocess, sys
cp = configparser.RawConfigParser()
cp.read(sys.argv[1])
sys.exit(subprocess.call(shlex.split(cp["profile " + sys.argv[2]]["credential_process"])))
' "${MCP_DIR}/config" "${1:-aws-pricing-mcp}" 2>"${WORK}/stderr")
	RC=$?
	STDERR=$(<"${WORK}/stderr")
}

run_config_process
if ((RC == 0)) && jq -e --arg k "${KEY_ID}" '.AccessKeyId == $k' <<<"${STDOUT}" >/dev/null; then
	pass
else
	fail "config: the aws-pricing-mcp profile runs credential-process.sh from HOME" "got exit ${RC}: ${STDOUT} / ${STDERR}"
fi

printf '%d passed, %d failed\n' "${PASSED}" "${FAILED}"
((FAILED == 0))
