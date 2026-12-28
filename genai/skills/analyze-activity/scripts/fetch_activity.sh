#!/bin/bash
# Fetch a period of ActivityWatch data, with the period before it, from the
# local server and print its analysis from analyze_activity.sh. This is the one command of the
# analyze-activity skill that sandbox.excludedCommands runs outside the
# sandbox, which blocks localhost, so it takes nothing but dates: the server
# is fixed, and every other argument is refused before any request.
# Usage: fetch_activity.sh [YYYYMMDD [YYYYMMDD]]
#   (no date):         the 7 days ending today.
#   YYYYMMDD:          the 7 days ending that day.
#   YYYYMMDD YYYYMMDD: the days from the first through the second, both
#                      included, at most 366 days.
# Exit codes: 1 when the server cannot be reached or the analysis fails,
# 2 for bad usage.
set -euo pipefail

readonly SERVER=http://127.0.0.1:5600
analyze="$(dirname "${BASH_SOURCE[0]}")/analyze_activity.sh"

usage() {
	echo "usage: $0 [YYYYMMDD [YYYYMMDD]]" >&2
	exit 2
}

(($# <= 2)) || usage
for arg in "$@"; do
	[[ ${arg} =~ ^[0-9]{8}$ ]] || usage
done
# The analyzer refuses impossible dates, a start after the end and a range
# over 366 days with exit 2; asking it before any request keeps those off the
# network too.
bash "${analyze}" "$@" --input - --print-query <<<'{}' >/dev/null

# request <path> [curl args...] — prints the response body, or reports why the
# server could not answer and returns 1. -q skips ~/.curlrc, and the other
# options keep curl to plain HTTP on this one URL without a proxy. The query
# returns the window events of each day of a period up to 31 days long and of
# the period before it, so it is given two minutes.
request() {
	local path=$1 body rc=0
	shift
	body=$(curl -q -sS --fail-with-body --max-time 120 --globoff --proto =http --noproxy '*' \
		"$@" "${SERVER}${path}" 2>&1) || rc=$?
	if ((rc == 0)); then
		printf '%s\n' "${body}"
	elif ((rc == 22)); then
		printf 'ActivityWatch が %s への要求を拒否しました: %s\n' "${path}" "${body}" >&2
		return 1
	elif ((rc == 28)); then
		printf 'ActivityWatch の %s が 120 秒以内に応答しませんでした。期間を短くして実行し直してください\n' "${path}" >&2
		return 1
	else
		printf 'ActivityWatch（%s）に接続できませんでした: %s\n' "${SERVER}" "${body}" >&2
		printf '%s\n' "ActivityWatch が起動しているか、genai/settings.json の sandbox.excludedCommands にこのスクリプトの登録があり、SKILL.md のコマンドを cd・パイプ・リダイレクトを付けずに単独で実行したかを確かめてください。" >&2
		return 1
	fi
}

# not_json <path> — reports a response that is not JSON and exits 1, since
# jq would exit 2, the code for bad usage.
not_json() {
	printf 'ActivityWatch の %s の応答が JSON ではありません\n' "$1" >&2
	exit 1
}

# The analyzer gets only the dates checked above and the server responses on
# stdin, so nothing from outside steers what it reads. The query results go
# to jq on stdin too, not as an argument: with the events they can run to
# tens of megabytes, past the limit on the size of arguments.
settings=$(request /api/0/settings)
saved=$(jq -cn --argjson settings "${settings}" '{settings: $settings}' 2>/dev/null) ||
	not_json /api/0/settings
body=$(bash "${analyze}" "$@" --input - --print-query <<<"${saved}")
results=$(request /api/0/query/ -H 'Content-Type: application/json' --data-binary @- <<<"${body}")
saved=$(jq -cn --argjson settings "${settings}" '{settings: $settings, query: input}' <<<"${results}" 2>/dev/null) ||
	not_json /api/0/query/
bash "${analyze}" "$@" --input - <<<"${saved}"
