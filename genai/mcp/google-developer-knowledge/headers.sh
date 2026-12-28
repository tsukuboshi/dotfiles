#!/bin/bash
# Headers helper for the Google Developer Knowledge MCP server: prints the
# JSON object of HTTP headers that Claude Code (headersHelper) and Codex
# (http_headers_helper) send to the remote server, an ADC access token and
# the quota project that bills the requests.
# Google answers 401 to Claude Code when no credentials come with the
# request, and its OAuth server has no dynamic client registration, so an
# Authorization header from gcloud stands in for the client's OAuth. Both
# clients run this again when a request gets 401 or 403, which is how an
# expired token is replaced.
# Docs: https://developers.google.com/knowledge/mcp
set -u

adc_file="${CLOUDSDK_CONFIG:-${HOME}/.config/gcloud}/application_default_credentials.json"

login='gcloud auth application-default login --project=<project>'

# gcloud's own message goes nowhere, since the client logs this stderr.
token=$(gcloud auth application-default print-access-token 2>/dev/null)
if [[ -z "${token}" ]]; then
	echo "google-developer-knowledge: no ADC token from gcloud; run ${login}" >&2
	exit 1
fi
# The quota project is the one gcloud auth application-default login
# --project saved, unless GOOGLE_CLOUD_QUOTA_PROJECT names another.
project=${GOOGLE_CLOUD_QUOTA_PROJECT:-$(jq -r '.quota_project_id // empty' "${adc_file}" 2>/dev/null)}
if [[ -z "${project}" ]]; then
	echo "google-developer-knowledge: no quota project in ADC; run ${login}, or set GOOGLE_CLOUD_QUOTA_PROJECT" >&2
	exit 1
fi
jq -n -c --arg token "${token}" --arg project "${project}" \
	'{"Authorization": "Bearer \($token)", "X-Goog-User-Project": $project}'
