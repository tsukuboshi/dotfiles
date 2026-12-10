#!/bin/bash
# credential_process for the AWS Pricing MCP server: prints the credentials in
# the file the auth-aws skill writes, as the JSON the AWS SDKs expect.
# The server opens a new boto3 session on each tool call, so this runs on
# every call and a re-run of /auth-aws applies without a reconnect.
# Output: https://docs.aws.amazon.com/sdkref/latest/guide/feature-process-credentials.html
# Never print the values: the SDK passes stderr on to the caller.
set -u

# Same path as auth-aws and SSO_PROFILE in common/.zshrc.
profile=${SSO_PROFILE:-$(getconf DARWIN_USER_TEMP_DIR)sso_profile}
if [[ ! -f "${profile}" ]]; then
	echo "aws-pricing: no AWS credentials found; run /auth-aws first" >&2
	exit 1
fi

# Only the file's values count, not ones inherited from the server's
# environment.
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_CREDENTIAL_EXPIRATION
# shellcheck source=/dev/null # written at run time by /auth-aws
. "${profile}" >/dev/null 2>&1

missing=()
for name in AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN; do
	[[ -z "${!name:-}" ]] && missing+=("${name}")
done
if ((${#missing[@]} > 0)); then
	echo "aws-pricing: ${missing[*]} missing from the credentials file; run /auth-aws again" >&2
	exit 1
fi

# Passed through the environment rather than --arg, which ps would show.
export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_CREDENTIAL_EXPIRATION
jq -n '
	{
		Version: 1,
		AccessKeyId: $ENV.AWS_ACCESS_KEY_ID,
		SecretAccessKey: $ENV.AWS_SECRET_ACCESS_KEY,
		SessionToken: $ENV.AWS_SESSION_TOKEN
	}
	+ if ($ENV.AWS_CREDENTIAL_EXPIRATION // "") == "" then {}
	else {Expiration: $ENV.AWS_CREDENTIAL_EXPIRATION} end'
