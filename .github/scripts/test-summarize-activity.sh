#!/bin/bash
# Run summarize_activity.sh of the summarize-activity skill against saved
# ActivityWatch responses (--input) and check the JSON it prints, then check
# that fetch_activity.sh, which runs outside the sandbox, takes only a date.
# The sandbox blocks both localhost connections and listening on a port, so
# no test talks to a server.
# Usage: bash .github/scripts/test-summarize-activity.sh
# shellcheck disable=SC2016 # the single-quoted strings are jq programs, expanded by jq
set -u

root=$(git rev-parse --show-toplevel) || exit 1
SCRIPT="${root}/genai/skills/summarize-activity/scripts/summarize_activity.sh"
FETCH="${root}/genai/skills/summarize-activity/scripts/fetch_activity.sh"
FAILED=0
PASSED=0

work=$(mktemp -d "${TMPDIR:-/tmp}/test-summarize-activity.XXXXXX")
input="${work}/input.json"
trap 'rm -f "$input"; rmdir "$work" 2>/dev/null' EXIT

# The period tested by default is the 7 days ending Wednesday 2026-12-30 in
# Japan time, where 10:00 is 01:00 UTC.
export TZ=Asia/Tokyo
NOW='2026-12-30T01:00:00Z'

pass() {
	PASSED=$((PASSED + 1))
}

fail() {
	FAILED=$((FAILED + 1))
	printf 'FAIL: %s\n  %s\n' "$1" "$2"
}

# write_input <jq program> — writes the --input file from a jq program run
# with $now bound to NOW.
write_input() {
	jq -n --arg now "${NOW}" "$1" >"${input}"
}

# run [script args...] — leaves stdout and stderr in OUTPUT and the exit code
# in RC.
run() {
	OUTPUT=$(bash "${SCRIPT}" "$@" 2>&1)
	RC=$?
}

# expect <name> <jq filter> — checks that the script exited 0 and the filter
# holds on its JSON.
expect() {
	if ((RC == 0)) && jq -e "$2" <<<"${OUTPUT}" >/dev/null 2>&1; then
		pass
	else
		fail "$1" "want exit 0 and $2, got exit ${RC}: ${OUTPUT}"
	fi
}

# expect_exit <name> <code> <want-message> — checks the exit code and that the
# output contains want-message.
expect_exit() {
	if ((RC == $2)) && [[ "${OUTPUT}" == *"$3"* ]]; then
		pass
	else
		fail "$1" "want exit $2 and '$3', got exit ${RC}: ${OUTPUT}"
	fi
}

# A day's query result: total seconds, then apps as [app, title, seconds].
DAY='def day($d; $rows): {
	duration: $d,
	apps: [$rows | group_by(.[0])[] | {duration: (map(.[2]) | add), data: {app: .[0][0]}}],
	titles: [$rows[] | {duration: .[2], data: {app: .[0], title: .[1]}}]
};
def empty_day: day(0; []);'

write_input "${DAY}"'{
	now: $now,
	settings: {startOfDay: "08:00"},
	query: [
		day(3600; [["Code", "a.py", 2400], ["Slack", "general", 1200]]),
		day(1800; [["Code", "b.py", 1800]]),
		day(600; [["Slack", "random", 600]]),
		empty_day, empty_day, empty_day, empty_day
	]
}'
run --input "${input}"
expect "per-day totals and the period total come from the query results" \
	'.total_seconds == 6000
	 and (.days | map(.seconds)) == [3600, 1800, 600, 0, 0, 0, 0]
	 and (.days | map(.date)) == ["2026-12-24", "2026-12-25", "2026-12-26", "2026-12-27", "2026-12-28", "2026-12-29", "2026-12-30"]'
expect "apps and titles are summed across days and sorted by time" \
	'.apps == [{app: "Code", seconds: 4200}, {app: "Slack", seconds: 1800}]
	 and .titles[0] == {app: "Code", title: "a.py", seconds: 2400}'
expect "without a date, the period is the 7 days ending today, each from startOfDay to the next" \
	'.period == {start: "2026-12-24T08:00:00+09:00", end: "2026-12-31T08:00:00+09:00"}
	 and .start_of_day == "08:00"'

NOW='2027-01-03T22:30:00Z' write_input "${DAY}"'{now: $now, settings: {startOfDay: "08:00"}, query: [range(7) | empty_day]}'
run --input "${input}"
expect "07:30 before startOfDay still belongs to the day before" \
	'.period == {start: "2026-12-28T08:00:00+09:00", end: "2027-01-04T08:00:00+09:00"}'

write_input "${DAY}"'{now: $now, settings: {}, query: [range(7) | empty_day]}'
run --input "${input}"
expect "a missing startOfDay starts days at midnight" \
	'.period == {start: "2026-12-24T00:00:00+09:00", end: "2026-12-31T00:00:00+09:00"} and .start_of_day == "00:00"'

write_input "${DAY}"'{now: $now, settings: {startOfDay: "08:00"}, query: [range(7) | empty_day]}'
run 20270102 --input "${input}"
expect "one date gives the 7 days ending that day, across a year boundary" \
	'.period == {start: "2026-12-27T08:00:00+09:00", end: "2027-01-03T08:00:00+09:00"}
	 and (.days | map(.date)) == ["2026-12-27", "2026-12-28", "2026-12-29", "2026-12-30", "2026-12-31", "2027-01-01", "2027-01-02"]'

write_input "${DAY}"'{now: $now, settings: {startOfDay: "08:00"}, query: [day(100; []), day(200; []), day(300; []), day(400; [])]}'
run 20261230 20270102 --input "${input}"
expect "two dates give the days from the first through the second" \
	'.period == {start: "2026-12-30T08:00:00+09:00", end: "2027-01-03T08:00:00+09:00"}
	 and .days == [{date: "2026-12-30", seconds: 100}, {date: "2026-12-31", seconds: 200}, {date: "2027-01-01", seconds: 300}, {date: "2027-01-02", seconds: 400}]
	 and .total_seconds == 1000'

write_input "${DAY}"'{now: $now, settings: {startOfDay: "08:00"}, query: [day(100; [])]}'
run 20261230 20261230 --input "${input}"
expect "the same date twice gives that one day" \
	'.period == {start: "2026-12-30T08:00:00+09:00", end: "2026-12-31T08:00:00+09:00"} and (.days | length) == 1'

write_input "${DAY}"'{now: $now, settings: {startOfDay: "08:00"}, query: [range(7) | empty_day]}'
run 20261230 20270102 --input "${input}"
expect_exit "query results that are not one per day of the range exit 1" 1 "4 日"

write_input '{now: $now, settings: {startOfDay: "08:00"}}'
run 20260101 20270101 --input "${input}" --print-query
expect "a range of 366 days is accepted" '(.timeperiods | length) == 366'
run 20260101 20270102 --input "${input}" --print-query
expect_exit "a range of 367 days is refused" 2 "366"
run 20270102 20261230 --input "${input}"
expect_exit "a start after the end is refused" 2 "usage:"
run 20261228 20261229 20261230 --input "${input}"
expect_exit "three dates are refused" 2 "usage:"

for bad in 20261332 20260230 2026-12-28 1228; do
	run "${bad}" --input "${input}"
	expect_exit "${bad} is refused as a date" 2 "YYYYMMDD"
	run 20261230 "${bad}" --input "${input}"
	expect_exit "${bad} is refused as the second date" 2 "YYYYMMDD"
done
run --bogus
expect_exit "an unknown option is refused" 2 "usage:"

write_input "${DAY}"'{now: $now, settings: {}, query: [range(7) | empty_day]}'
run --input "${input}"
expect "without categories, categories is null" '.categories == null'

write_input "${DAY}"'{now: $now, settings: {}, query: [range(7) | empty_day + {urls: []}]}'
run --input "${input}"
expect "without a window event that has a URL, domains is null" '.domains == null'

# The macOS window watcher adds the URL of the front tab to the window events
# of a supported browser; merge_events_by_keys(events, ["url"]) returns them.
write_input "${DAY}"'{
	now: $now,
	settings: {startOfDay: "08:00"},
	query: [
		day(1000; [["Google Chrome", "Docs", 1000]]) + {urls: [
			{duration: 300, data: {app: "Google Chrome", url: "https://github.com/a/b"}},
			{duration: 200, data: {app: "Arc", url: "https://GitHub.com:443/c?d=1"}},
			{duration: 100, data: {app: "Safari", url: "https://user@docs.python.org/3/"}},
			{duration: 40, data: {app: "Google Chrome", url: "about:blank"}},
			{duration: 30, data: {app: "Google Chrome", url: "chrome://newtab/"}},
			{duration: 20, data: {app: "Google Chrome", url: "file://host/tmp/a.html"}}
		]},
		day(0; []) + {urls: [{duration: 400, data: {app: "Google Chrome", url: "http://github.com/"}}]},
		empty_day, empty_day, empty_day, empty_day, empty_day
	]
}'
run --input "${input}"
expect "domains merge web URLs on one host across days and skip about:, chrome:// and file:// URLs" \
	'.domains == [{domain: "github.com", seconds: 900}, {domain: "docs.python.org", seconds: 100}]'

write_input "${DAY}"'{
	now: $now,
	settings: {startOfDay: "08:00"},
	query: [
		day(1000; []) + {categories: [
			{duration: 600, data: {"$category": ["Work", "Programming"]}},
			{duration: 400, data: {"$category": ["Uncategorized"]}}
		]},
		day(1000; []) + {categories: [{duration: 1000, data: {"$category": ["Work", "Programming"]}}]},
		empty_day, empty_day, empty_day, empty_day, empty_day
	]
}'
run --input "${input}"
expect "categories are joined with > and given their share of the total" \
	'.categories == [{category: "Work > Programming", seconds: 1600, ratio: 0.8}, {category: "Uncategorized", seconds: 400, ratio: 0.2}]'

write_input '{now: $now, settings: {startOfDay: "08:00"}}'
run --input "${input}" --print-query
expect "the query has one period per day, takes URLs from the window events and leaves out categories without classes" \
	'(.timeperiods | length) == 7
	 and .timeperiods[0] == "2026-12-24T08:00:00+09:00/2026-12-25T08:00:00+09:00"
	 and (.query | map(select(test("categorize|categories"))) | length) == 0
	 and (.query | map(select(test("query_bucket"))) | length) == 2
	 and (.query[-1] | startswith("RETURN = {\"duration\": sum_durations(events)")
		and contains("\"urls\": sort_by_duration(merge_events_by_keys(events, [\"url\"]))"))'

write_input '{
	now: $now,
	settings: {startOfDay: "08:00", classes: [
		{id: 1, name: ["Work"], rule: {type: "none"}},
		{id: 2, name: ["Work", "Programming"], rule: {type: "regex", regex: "Code|\"x\"", ignore_case: true, priority: null}}
	]}
}'
run --input "${input}" --print-query
expect "classes become the categorize argument, without No rule categories or null fields" \
	'.query | any(. == "events = categorize(events, [[[\"Work\",\"Programming\"],{\"type\":\"regex\",\"regex\":\"Code|\\\"x\\\"\",\"ignore_case\":true}]]);")
	 and (.[-1] | contains("\"categories\": "))'

: >"${input}"
run --input "${input}"
expect_exit "an empty input file exits 1" 1 "JSON"
write_input '{now: $now, settings: {}, query: [{duration: 1, apps: [], titles: []}]}'
run --input "${input}"
expect_exit "query results that are not one per day exit 1" 1 "7 日"

write_input "${DAY}"'{now: $now, settings: {}, query: [range(7) | empty_day + {urls: [{duration: 30, data: {}}]}]}'
run --input "${input}"
expect "merged events without a usable URL leave domains null" '.domains == null'

write_input '{now: $now, settings: "08:00", query: []}'
run --input "${input}"
expect_exit "settings that are not an object exit 1" 1 "settings"
write_input '{now: "next week", settings: {}, query: []}'
run --input "${input}"
expect_exit "a now that is not a UTC ISO 8601 time exits 1" 1 "now"

write_input "${DAY}"'{now: $now, settings: {startOfDay: "08:00"}, query: [range(7) | empty_day]}'
OUTPUT=$(bash "${SCRIPT}" --input - <"${input}" 2>&1)
RC=$?
expect "--input - reads the responses from stdin" '.period.start == "2026-12-24T08:00:00+09:00"'

run --url http://127.0.0.1:9
expect_exit "the summarizer has no --url, since it never talks to the server" 2 "--url"

# fetch_activity.sh is the one command run outside the sandbox, so it takes
# nothing but up to two dates and never reaches the network with anything else.
for args in "--url http://example.com" "--input ${input}" "--print-query" "20261228 20261229 20261230" \
	"2026122" "x20261228" "20261228 x" "20261228 --print-query" "20261332" "20270102 20261230" "20260101 20270102"; do
	# shellcheck disable=SC2086 # split on purpose into the arguments listed
	OUTPUT=$(bash "${FETCH}" ${args} 2>&1)
	RC=$?
	expect_exit "fetch_activity.sh refuses '${args}'" 2 "usage:"
done

# The URL of fetch_activity.sh is fixed, so its connection failure is tried
# where nothing answers at 127.0.0.1:5600: in CI, or in the sandbox, which
# blocks localhost. With ActivityWatch reachable, the case is skipped.
if curl -q -s --max-time 2 -o /dev/null http://127.0.0.1:5600/ 2>/dev/null; then
	printf 'SKIP: ActivityWatch answers at 127.0.0.1:5600, so the connection failure is not tried\n'
else
	for args in "" "20261230" "20261230 20270102"; do
		# shellcheck disable=SC2086 # split on purpose into the arguments listed
		OUTPUT=$(bash "${FETCH}" ${args} 2>&1)
		RC=$?
		expect_exit "fetch_activity.sh takes '${args}' and exits 1, naming what to check, when it cannot connect" 1 "excludedCommands"
	done
fi

printf '%d passed, %d failed\n' "${PASSED}" "${FAILED}"
((FAILED == 0))
