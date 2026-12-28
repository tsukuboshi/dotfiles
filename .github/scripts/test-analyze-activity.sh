#!/bin/bash
# Run analyze_activity.sh of the analyze-activity skill against saved
# ActivityWatch responses (--input) and check the JSON it prints, then check
# that fetch_activity.sh, which runs outside the sandbox, takes only a date.
# The sandbox blocks both localhost connections and listening on a port, so
# no test talks to a server.
# Usage: bash .github/scripts/test-analyze-activity.sh
# shellcheck disable=SC2016 # the single-quoted strings are jq programs, expanded by jq
set -u

root=$(git rev-parse --show-toplevel) || exit 1
SCRIPT="${root}/genai/skills/analyze-activity/scripts/analyze_activity.sh"
FETCH="${root}/genai/skills/analyze-activity/scripts/fetch_activity.sh"
FAILED=0
PASSED=0

work=$(mktemp -d "${TMPDIR:-/tmp}/test-analyze-activity.XXXXXX")
input="${work}/input.json"
trap 'rm -f "$input"; rmdir "$work" 2>/dev/null' EXIT

# The period tested by default is the 7 days ending Wednesday 2026-12-30 in
# Japan time, where 10:00 is 01:00 UTC, and the period before it is the 7
# days ending 2026-12-23. The query results come one per day, those of the
# period before first.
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

# A day's query result: total seconds, then apps as [app, seconds]. An event
# is a window event of the day, with its timestamp as the server writes it;
# 01:00 UTC is 10:00 in Japan.
DAY='def day($d; $apps): {duration: $d, apps: [$apps[] | {duration: .[1], data: {app: .[0]}}]};
def empty_day: day(0; []);
def ev($t; $d; $app): {timestamp: $t, duration: $d, data: {app: $app}};
def evc($t; $d; $app; $cat): ev($t; $d; $app) | .data["$category"] = $cat;
def with_events($d; $events): day($d; []) + {events: $events};'

# --- The period and the period before it -----------------------------------

write_input "${DAY}"'{
	now: $now,
	settings: {startOfDay: "08:00"},
	query: [
		day(1000; [["Code", 1000]]), empty_day, empty_day, empty_day, empty_day, empty_day, day(500; [["Mail", 500]]),
		day(3600; [["Code", 2400], ["Slack", 1200]]),
		day(1800; [["Code", 1800]]),
		day(600; [["Slack", 600]]),
		empty_day, empty_day, empty_day, empty_day
	]
}'
run --input "${input}"
expect "per-day totals come from the second half of the query results, the period itself" \
	'(.days | map(.seconds)) == [3600, 1800, 600, 0, 0, 0, 0]
	 and (.days | map(.date)) == ["2026-12-24", "2026-12-25", "2026-12-26", "2026-12-27", "2026-12-28", "2026-12-29", "2026-12-30"]
	 and (.days | map(.weekday)) == ["Thu", "Fri", "Sat", "Sun", "Mon", "Tue", "Wed"]'
expect "the total is set against the period before it" \
	'.total == {seconds: 6000, previous_seconds: 1500, delta_seconds: 4500}'
expect "app changes are the largest first, and an app of only the period before shows a negative change" \
	'.changes.apps == [
		{app: "Code", seconds: 4200, previous_seconds: 1000, delta_seconds: 3200},
		{app: "Slack", seconds: 1800, previous_seconds: 0, delta_seconds: 1800},
		{app: "Mail", seconds: 0, previous_seconds: 500, delta_seconds: -500}
	]'
expect "without categories, category changes and the uncategorized time are null" \
	'.changes.categories == null and .uncategorized == null'
expect "the lists of top apps, titles, domains and categories, which the UI shows, are left out" \
	'has("apps") or has("titles") or has("domains") or has("categories") | not'
expect "without a date, the period is the 7 days ending today, after the 7 days before it" \
	'.period == {start: "2026-12-24T08:00:00+09:00", end: "2026-12-31T08:00:00+09:00"}
	 and .previous_period == {start: "2026-12-17T08:00:00+09:00", end: "2026-12-23T10:00:00+09:00"}
	 and .start_of_day == "08:00" and .work_hours == {start: "09:00", end: "18:00"}'

NOW='2027-01-03T22:30:00Z' write_input "${DAY}"'{now: $now, settings: {startOfDay: "08:00"}, query: [range(14) | empty_day]}'
run --input "${input}"
expect "07:30 before startOfDay still belongs to the day before" \
	'.period == {start: "2026-12-28T08:00:00+09:00", end: "2027-01-04T08:00:00+09:00"}'

write_input "${DAY}"'{now: $now, settings: {}, query: [range(14) | empty_day]}'
run --input "${input}"
expect "a missing startOfDay starts days at midnight" \
	'.period == {start: "2026-12-24T00:00:00+09:00", end: "2026-12-31T00:00:00+09:00"} and .start_of_day == "00:00"'

write_input "${DAY}"'{now: $now, settings: {startOfDay: "08:00"}, query: [range(14) | empty_day]}'
run 20270102 --input "${input}"
expect "one date gives the 7 days ending that day, across a year boundary" \
	'.period == {start: "2026-12-27T08:00:00+09:00", end: "2027-01-03T08:00:00+09:00"}
	 and (.days | map(.date)) == ["2026-12-27", "2026-12-28", "2026-12-29", "2026-12-30", "2026-12-31", "2027-01-01", "2027-01-02"]'

write_input "${DAY}"'{now: $now, settings: {startOfDay: "08:00"}, query: [range(4) | empty_day] + [day(100; []), day(200; []), day(300; []), day(400; [])]}'
run 20261230 20270102 --input "${input}"
expect "two dates give the days from the first through the second, after as many days before them" \
	'.period == {start: "2026-12-30T08:00:00+09:00", end: "2027-01-03T08:00:00+09:00"}
	 and .previous_period == {start: "2026-12-26T08:00:00+09:00", end: "2026-12-30T08:00:00+09:00"}
	 and (.days | map({date, seconds})) == [{date: "2026-12-30", seconds: 100}, {date: "2026-12-31", seconds: 200}, {date: "2027-01-01", seconds: 300}, {date: "2027-01-02", seconds: 400}]
	 and .total.seconds == 1000'

write_input "${DAY}"'{now: $now, settings: {startOfDay: "08:00"}, query: [empty_day, day(100; [])]}'
run 20261230 20261230 --input "${input}"
expect "the same date twice gives that one day" \
	'.period == {start: "2026-12-30T08:00:00+09:00", end: "2026-12-31T08:00:00+09:00"} and (.days | length) == 1'

write_input "${DAY}"'{now: $now, settings: {startOfDay: "08:00"}, query: [range(7) | empty_day]}'
run 20261230 20270102 --input "${input}"
expect_exit "query results that are not one per day of both periods exit 1" 1 "8 日"

write_input '{now: $now, settings: {startOfDay: "08:00"}}'
run --input "${input}" --print-query
expect "the query has one period per day, the 7 days before first, and returns the events" \
	'(.timeperiods | length) == 14
	 and .timeperiods[0] == "2026-12-17T08:00:00+09:00/2026-12-18T08:00:00+09:00"
	 and .timeperiods[6] == "2026-12-23T08:00:00+09:00/2026-12-23T10:00:00+09:00"
	 and .timeperiods[7] == "2026-12-24T08:00:00+09:00/2026-12-25T08:00:00+09:00"
	 and (.query | map(select(test("categorize|categories|Uncategorized"))) | length) == 0
	 and (.query | map(select(test("query_bucket"))) | length) == 2
	 and (.query[-1] | startswith("RETURN = {\"duration\": sum_durations(events)")
		and contains("\"apps\": sort_by_duration(merge_events_by_keys(events, [\"app\"]))")
		and contains("\"events\": sort_by_timestamp(events)")
		and (contains("titles") or contains("urls") | not))'

write_input '{now: $now, settings: {startOfDay: "08:00"}}'
run 20260101 20270101 --input "${input}" --print-query
expect "a range of 366 days is accepted, and its query leaves the events out" \
	'(.timeperiods | length) == 732 and (.query[-1] | contains("\"events\":") | not)'
run 20261201 20261231 --input "${input}" --print-query
expect "a range of 31 days still returns the events" \
	'(.timeperiods | length) == 62 and (.query[-1] | contains("\"events\": sort_by_timestamp(events)"))'
run 20261201 20270101 --input "${input}" --print-query
expect "a range of 32 days leaves the events out" '.query[-1] | contains("\"events\":") | not'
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

# --- Categories ------------------------------------------------------------

write_input '{
	now: $now,
	settings: {startOfDay: "08:00", classes: [
		{id: 1, name: ["Work"], rule: {type: "none"}},
		{id: 2, name: ["Work", "Programming"], rule: {type: "regex", regex: "Code|\"x\"", ignore_case: true, priority: null}}
	]}
}'
run --input "${input}" --print-query
expect "classes become the categorize argument, without No rule categories or null fields, and the uncategorized events are merged by title and URL" \
	'.query | any(. == "events = categorize(events, [[[\"Work\",\"Programming\"],{\"type\":\"regex\",\"regex\":\"Code|\\\"x\\\"\",\"ignore_case\":true}]]);")
	 and any(. == "uncategorized = filter_keyvals(events, \"$category\", [[\"Uncategorized\"]]);")
	 and (.[-1] | contains("\"categories\": sort_by_duration(merge_events_by_keys(events, [\"$category\"]))")
		and contains("\"uncategorized_titles\": sort_by_duration(merge_events_by_keys(uncategorized, [\"app\", \"title\"]))")
		and contains("\"uncategorized_urls\": sort_by_duration(merge_events_by_keys(uncategorized, [\"url\"]))"))'

write_input "${DAY}"'{
	now: $now,
	settings: {startOfDay: "08:00"},
	query: [
		day(1000; []) + {categories: [{duration: 1000, data: {"$category": ["Work", "Meeting"]}}]},
		empty_day, empty_day, empty_day, empty_day, empty_day, empty_day,
		day(1000; []) + {
			categories: [
				{duration: 600, data: {"$category": ["Work", "Programming"]}},
				{duration: 400, data: {"$category": ["Uncategorized"]}}
			],
			uncategorized_titles: [
				{duration: 300, data: {app: "Google Chrome", title: "Docs"}},
				{duration: 100, data: {app: "Finder", title: "Downloads"}}
			],
			uncategorized_urls: [
				{duration: 200, data: {app: "Google Chrome", url: "https://GitHub.com:443/a"}},
				{duration: 100, data: {app: "Arc", url: "https://user@github.com/b?c=1"}},
				{duration: 40, data: {app: "Google Chrome", url: "chrome://newtab/"}},
				{duration: 30, data: {app: "Google Chrome", url: "about:blank"}}
			]
		},
		day(1000; []) + {categories: [{duration: 1000, data: {"$category": ["Work", "Programming"]}}]},
		empty_day, empty_day, empty_day, empty_day, empty_day
	]
}'
run --input "${input}"
expect "category changes are joined with > and set against the period before it" \
	'.changes.categories == [
		{category: "Work > Programming", seconds: 1600, previous_seconds: 0, delta_seconds: 1600},
		{category: "Work > Meeting", seconds: 0, previous_seconds: 1000, delta_seconds: -1000},
		{category: "Uncategorized", seconds: 400, previous_seconds: 0, delta_seconds: 400}
	]'
expect "the uncategorized time comes with its top titles and web domains" \
	'.uncategorized == {
		seconds: 400, ratio: 0.2,
		titles: [{app: "Google Chrome", title: "Docs", seconds: 300}, {app: "Finder", title: "Downloads", seconds: 100}],
		domains: [{domain: "github.com", seconds: 300}]
	}'

# --- Events: hours, working hours, focus and switches ----------------------
# One day, Monday 2026-12-28, from 08:00 to 08:00 the next day, after Sunday
# 2026-12-27 as the period before it.

write_input "${DAY}"'{
	now: $now,
	settings: {startOfDay: "08:00"},
	query: [empty_day + {events: []}, with_events(9000; [
		ev("2026-12-27T23:30:00Z"; 1800; "Code"),
		ev("2026-12-28T01:30:00.250000+00:00"; 3600; "Code"),
		ev("2026-12-28T09:00:00+00:00"; 1800; "Code"),
		ev("2026-12-28T09:30:00Z"; 1800; "Code")
	])]
}'
run 20261228 20261228 --input "${input}"
expect "an event across the hour is split between the two hours" \
	'(.hours | length) == 24
	 and (.hours[10] | {hour, seconds}) == {hour: 10, seconds: 1800}
	 and (.hours[11] | {hour, seconds}) == {hour: 11, seconds: 1800}
	 and .hours[8].seconds == 1800 and .hours[18].seconds == 3600'
expect "the first and last active times are local clock times" \
	'.days[0].first_active == "08:30" and .days[0].last_active == "19:00"'
expect "time before 09:00 and from 18:00 on a weekday is overtime" \
	'.overtime == {weekday_seconds: 5400, weekend_seconds: 0} and .days[0].overtime_seconds == 5400'

write_input "${DAY}"'{
	now: $now,
	settings: {startOfDay: "08:00"},
	query: [empty_day + {events: []}, with_events(1200; [ev("2026-12-26T05:00:00Z"; 1200; "Code")])]
}'
run 20261226 20261226 --input "${input}"
expect "every hour of a weekend is overtime" '.overtime == {weekday_seconds: 0, weekend_seconds: 1200}'

write_input "${DAY}"'{
	now: $now,
	settings: {startOfDay: "08:00"},
	query: [empty_day + {events: []}, with_events(6990; [
		ev("2026-12-28T01:00:00Z"; 1500; "Code"),
		ev("2026-12-28T02:00:00Z"; 1200; "Code"),
		ev("2026-12-28T02:20:00Z"; 30; "Slack"),
		ev("2026-12-28T02:20:30Z"; 600; "Code"),
		ev("2026-12-28T03:00:00Z"; 1200; "Code"),
		ev("2026-12-28T03:20:00Z"; 60; "Slack"),
		ev("2026-12-28T03:21:00Z"; 600; "Code"),
		ev("2026-12-28T04:00:00Z"; 1200; "Code"),
		ev("2026-12-28T04:22:00Z"; 600; "Code")
	])]
}'
run 20261228 20261228 --input "${input}"
expect "25 minutes of one app make a focus block, which a stay elsewhere under 60 seconds does not break, but one of 60 seconds or a gap of 2 minutes does" \
	'.focus.blocks == 2 and .focus.seconds == 3330
	 and .focus.longest == {key: "Code", start: "2026-12-28T11:00", seconds: 1830}
	 and .days[0].focus_seconds == 3330
	 and .hours[10].focus_seconds == 1500 and .hours[11].focus_seconds == 1830'

write_input "${DAY}"'{
	now: $now,
	settings: {startOfDay: "08:00"},
	query: [empty_day + {events: []}, with_events(1600; [
		evc("2026-12-28T01:00:00Z"; 800; "Code"; ["Work", "Programming"]),
		evc("2026-12-28T01:13:20Z"; 800; "Terminal"; ["Work", "Programming"])
	])]
}'
run 20261228 20261228 --input "${input}"
expect "with categories, a focus block follows the category across apps" \
	'.focus.blocks == 1 and .focus.longest.key == "Work > Programming" and .focus.longest.seconds == 1600'

write_input "${DAY}"'{
	now: $now,
	settings: {startOfDay: "08:00"},
	query: [
		with_events(1800; [ev("2026-12-27T01:00:00Z"; 1800; "Code")]),
		with_events(3600; [
			ev("2026-12-28T01:00:00Z"; 1770; "Code"),
			ev("2026-12-28T01:29:30Z"; 30; "Slack"),
			ev("2026-12-28T01:30:00Z"; 1770; "Code"),
			ev("2026-12-28T01:59:30Z"; 30; "Slack")
		])
	]
}'
run 20261228 20261228 --input "${input}"
expect "app switches per active hour and the apps of short stays come from the events" \
	'.focus.switches_per_hour == 3 and .days[0].switches == 3
	 and .focus.interrupters == [{app: "Slack", count: 1}]'
expect "the focus of the period before comes from its own events" \
	'.focus.previous == {blocks: 1, seconds: 1800, ratio: 1, switches_per_hour: 0}
	 and .focus.ratio == 0.992'

write_input "${DAY}"'{now: $now, settings: {startOfDay: "08:00"}, query: [range(64) | day(100; [])]}'
run 20261201 20270101 --input "${input}"
expect "over 31 days, the metrics from the events are null" \
	'.focus == null and .hours == null and .overtime == null
	 and .days[0].first_active == null and .days[0].focus_seconds == null and .total.seconds == 3200'

# A sequence of [app, seconds] stays back to back from 10:00 on Monday
# 2026-12-28, as that day's events.
SEQ='def seq($stays): reduce $stays[] as $x ({t: ("2026-12-28T01:00:00Z" | fromdate), out: []};
	.out += [ev(.t | todate; $x[1]; $x[0])] | .t += $x[1]) | .out;'

write_input "${DAY}${SEQ}"'{
	now: $now,
	settings: {startOfDay: "08:00"},
	query: [empty_day + {events: []}, with_events(1800; [seq([range(45) | ["Slack", 20], ["Mail", 20]])[] | .data["$category"] = ["Uncategorized"]])]
}'
run 20261228 20261228 --input "${input}"
expect "moving between uncategorized apps makes no focus block" '.focus.blocks == 0'

write_input "${DAY}${SEQ}"'{
	now: $now,
	settings: {startOfDay: "08:00"},
	query: [empty_day + {events: []}, with_events(2392; seq([range(46) | ["Slack", 2], ["Code", 50]]))]
}'
run 20261228 20261228 --input "${input}"
expect "a focus block goes to the app that takes the time, even when another app opens it" \
	'.focus.blocks == 1 and .focus.longest.key == "Code"'

write_input "${DAY}${SEQ}"'{
	now: $now,
	settings: {startOfDay: "08:00"},
	query: [empty_day + {events: []}, with_events(420; seq([["Code", 120], ["Chrome", 30], ["Code", 120], ["Chrome", 30], ["Code", 120]]))]
}'
run 20261228 20261228 --input "${input}"
expect "a short stay between two stays in another app is an interruption" '.focus.interrupters == [{app: "Chrome", count: 2}]'

write_input "${DAY}${SEQ}"'{
	now: $now,
	settings: {startOfDay: "08:00"},
	query: [empty_day + {events: []}, with_events(400; seq([range(5) | ["Code", 50], ["Chrome", 30]]))]
}'
run 20261228 20261228 --input "${input}"
expect "short stays back and forth between two apps interrupt neither" '.focus.interrupters == []'

write_input "${DAY}"'{now: $now, settings: {startOfDay: "08:00"}, query: [range(14) | empty_day]}'
run 20261230 --input "${input}" --print-query
expect "a period ending today is set against the period before it cut at the same time of day" \
	'.timeperiods[6] == "2026-12-23T08:00:00+09:00/2026-12-23T10:00:00+09:00"'
run 20261229 --input "${input}" --print-query
expect "a period that ended is set against the whole period before it" \
	'.timeperiods[6] == "2026-12-22T08:00:00+09:00/2026-12-23T08:00:00+09:00"'

# --- Errors ----------------------------------------------------------------

: >"${input}"
run --input "${input}"
expect_exit "an empty input file exits 1" 1 "JSON"
write_input '{now: $now, settings: {}, query: [{duration: 1, apps: []}]}'
run --input "${input}"
expect_exit "query results that are not one per day exit 1" 1 "14 日"

write_input '{now: $now, settings: "08:00", query: []}'
run --input "${input}"
expect_exit "settings that are not an object exit 1" 1 "settings"
write_input '{now: "next week", settings: {}, query: []}'
run --input "${input}"
expect_exit "a now that is not a UTC ISO 8601 time exits 1" 1 "now"

write_input "${DAY}"'{now: $now, settings: {startOfDay: "08:00"}, query: [range(14) | empty_day]}'
OUTPUT=$(bash "${SCRIPT}" --input - <"${input}" 2>&1)
RC=$?
expect "--input - reads the responses from stdin" '.period.start == "2026-12-24T08:00:00+09:00"'

run --url http://127.0.0.1:9
expect_exit "the analyzer has no --url, since it never talks to the server" 2 "--url"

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
