#!/bin/bash
# Launcher for the AWS Pricing MCP server. It points the server at an AWS
# config whose credential_process reads the file /auth-aws writes, so each
# tool call picks up the latest credentials without a reconnect.
# AWS_PRICING_MCP_TMPDIR replaces the user temp dir, for the tests.
set -eu

dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
temp_dir=${AWS_PRICING_MCP_TMPDIR:-$(getconf DARWIN_USER_TEMP_DIR)}
config="${temp_dir%/}/aws-pricing-mcp.config"

# credential_process expands no ~, so the absolute path is written at run
# time rather than kept in a tracked file. botocore splits the value with
# shlex, so the quotes keep a path with spaces in one piece.
# mktemp creates the file readable by its owner only, and mv swaps it in
# whole, so a client starting at the same time never reads it half written.
tmp=$(mktemp "${config}.XXXXXX")
printf '[default]\ncredential_process = "%s/credential-process.sh"\n' "${dir}" >"${tmp}"
mv -f "${tmp}" "${config}"

# Credentials in the environment would win over the config file.
unset AWS_PROFILE AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
# AWS_REGION only picks the Pricing API endpoint, which us-east-1 serves.
# The server runs with the credentials /auth-aws wrote, so the version is
# pinned and --exclude-newer holds its dependencies to that date as well,
# keeping a new release from running until it is raised here by hand.
AWS_CONFIG_FILE=${config} AWS_SHARED_CREDENTIALS_FILE=/dev/null AWS_REGION=us-east-1 \
	exec uvx --exclude-newer 2026-12-04T00:00:00Z awslabs.aws-pricing-mcp-server==1.1.3
