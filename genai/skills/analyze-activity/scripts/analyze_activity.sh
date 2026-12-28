#!/bin/bash
# Analyze a period of ActivityWatch data as JSON, for finding what to change
# in how the time is spent: active (not AFK) time set against the period just
# before it, focus blocks and app switches, active time per hour, time
# outside working hours, and the time the categories leave uncategorized.
# Lists of the top apps, titles and domains, which the ActivityWatch UI
# shows, are left out.
# Domains come from the url that the macOS window watcher adds to the window
# events of a supported browser (Chrome, Safari, Arc, Brave and others).
# It never talks to the server: fetch_activity.sh, the one command of the
# skill run outside the sandbox, fetches the responses and pipes them in, and
# the tests pass saved ones.
# Usage: analyze_activity.sh [YYYYMMDD [YYYYMMDD]] --input <file|-> [--print-query]
#   (no date):     the 7 days ending today.
#   YYYYMMDD:      the 7 days ending that day.
#   YYYYMMDD YYYYMMDD: the days from the first through the second, both
#                  included, at most 366 days.
#   --input:       the responses, from a file or - for stdin: a JSON object
#                  {"settings": <GET /api/0/settings>, "query":
#                  <POST /api/0/query/, one result per day of the period
#                  before and then of the period>, "now": "<UTC ISO 8601 time
#                  pinning today>"}. Only settings is read with --print-query.
#   --print-query: print the request body for /api/0/query/ and stop.
# The period before is as many days, ending the day before the period starts.
# Days start at the startOfDay setting of ActivityWatch, in the local time
# zone, whose UTC offset is read once from `date +%z`; a period across a
# daylight saving change is off by that hour on one side.
# Exit codes: 1 when the input cannot be read or analyzed, 2 for bad usage.
# shellcheck disable=SC2016 # the single-quoted strings are jq programs, expanded by jq
set -euo pipefail

TOP=10
INTERRUPTERS_TOP=5
# Working hours, Monday to Friday, as local hours from WORK_START to WORK_END.
WORK_START=9
WORK_END=18
# A focus block is a stretch of one category (of one app, without categories
# or for uncategorized time) at least FOCUS_MIN seconds long that neither
# another category nor idle time breaks for GAP_MAX seconds or more, and that
# the category holds for at least FOCUS_SHARE of. A stay in an app shorter
# than GAP_MAX between two stays in another app counts as an interruption.
FOCUS_MIN=1500
GAP_MAX=60
FOCUS_SHARE=0.8
# Focus, hours and overtime need the events one by one, a few thousand a day,
# so a period longer than this many days goes without them.
EVENTS_MAX_DAYS=31
input=
dates=()
print_query=false

usage() {
	echo "usage: $0 [YYYYMMDD [YYYYMMDD]] --input <file|-> [--print-query]" >&2
}

# fail <message> — reports why the input could not be analyzed and exits 1.
fail() {
	printf 'analyze_activity.sh: %s\n' "$1" >&2
	exit 1
}

# Any other failing command, such as jq on input of an unexpected shape.
trap 'fail "集計に失敗しました（${BASH_SOURCE[0]##*/} の ${LINENO} 行目）"' ERR

# bad_usage <message> — reports a usage error and exits 2.
bad_usage() {
	printf 'analyze_activity.sh: %s\n' "$1" >&2
	usage
	exit 2
}

# The jq functions shared by every step.
JQ_LIB='
# "+0900" or "+09:00" -> 32400
def offset_seconds:
	sub(":"; "")
	| capture("^(?<sign>[+-])(?<h>[0-9]{2})(?<m>[0-9]{2})$")
	| ((.h | tonumber) * 3600 + (.m | tonumber) * 60) * (if .sign == "-" then -1 else 1 end);

# "+0900" -> "+09:00"
def offset_label: .[0:3] + ":" + .[3:5];

# startOfDay as "HH:MM", or "00:00" when unset or malformed.
def start_of_day:
	if type == "string" and test("^([01][0-9]|2[0-3]):[0-5][0-9]$") then . else "00:00" end;

def hhmm_seconds: split(":") | (.[0] | tonumber) * 3600 + (.[1] | tonumber) * 60;

# 9 -> "09:00"
def hour_label: (if . < 10 then "0" else "" end) + tostring + ":00";

# A real date: strptime refuses month 13, and the round trip refuses Feb 30.
def valid_date: test("^[0-9]{8}$") and ((try (strptime("%Y%m%d") | mktime | strftime("%Y%m%d")) catch "") == .);

# "YYYYMMDD" -> days since 1970-01-01.
def day_number: strptime("%Y%m%d") | mktime / 86400 | floor;

# "YYYYMMDD" -> "Mon", computed rather than taken from strftime("%a"), which
# follows the locale. 1970-01-01 was a Thursday.
def weekday_name: ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][(day_number + 4) % 7];

# Why the dates cannot make a period, or nothing when they can: at most two
# real dates, the first not after the second, at most 366 days apart.
def check_dates($dates):
	if ($dates | length) > 2 then "日付は 2 つまでにしてください"
	elif any($dates[]; valid_date | not) then
		"日付は実在する YYYYMMDD で渡してください: \([$dates[] | select(valid_date | not)] | join(" "))"
	elif ($dates | length) == 2 and $dates[0] > $dates[1] then "開始日 \($dates[0]) が終了日 \($dates[1]) より後です"
	elif ($dates | length) == 2 and ($dates[1] | day_number) - ($dates[0] | day_number) + 1 > 366 then
		"期間は 366 日までにしてください"
	else empty end;

# The period as {start_of_day, days, previous_days}, each day {date, start,
# end}, start and end being ISO 8601 with the offset. Input: the settings.
# With no date it is the 7 days ending today, the day of $now that began at
# startOfDay; with one, the 7 days ending that day; with two, the days from
# the first through the second. previous_days are as many days before them;
# when the period is not over at $now, the last of them ends as many days
# before $now, so that a day in progress is set against as much of a day.
# Days after today are left whole, having no data to set against yet.
def period($now; $offset; $dates):
	(.startOfDay | start_of_day) as $sod
	| ($sod | hhmm_seconds) as $sod_seconds
	| ($offset | offset_label) as $label
	| ($now + ($offset | offset_seconds)) as $local_now
	| (if ($dates | length) == 0 then ($local_now - $sod_seconds) / 86400 | floor
	   else $dates[-1] | day_number end) as $last
	| (if ($dates | length) == 2 then $dates[0] | day_number else $last - 6 end) as $first
	| ($last - $first + 1) as $length
	| def iso: (. | floor | strftime("%Y-%m-%dT%H:%M:%S")) + $label;
	  def days($from; $to; $cut): [range($from; $to + 1) | . * 86400 | {
		date: strftime("%Y-%m-%d"),
		start: (. + $sod_seconds | iso),
		end: ((. + $sod_seconds) as $start | ($start + 86400) as $end
			| if $cut > $start and $cut < $end then $cut else $end end | iso)
	  }];
	{
		start_of_day: $sod,
		days: days($first; $last; infinite),
		previous_days: days($first - $length; $first - 1; $local_now - $length * 86400)
	};

# The classes of the settings as the [[name...], rule] pairs categorize takes,
# leaving out "No rule" categories, which match nothing, and null fields.
def query_classes:
	[(.classes // [])[] | select(.rule.type != null and .rule.type != "none")
		| [.name, (.rule | with_entries(select(.value != null)))]];

# The query statements run once per day. Without classes, "categories" and
# the uncategorized events are left out of RETURN, which the analysis then
# reports as null; "events", the window events one by one, is left out of a
# long period. "uncategorized_urls" comes from the window events themselves:
# on macOS the window watcher adds the front tab url to the events of a
# supported browser, and merge_events_by_keys drops the events of other
# apps, which have no url.
def query_lines($classes; $with_events):
	[
		"window = flood(query_bucket(find_bucket(\"aw-watcher-window_\")));",
		"afk = flood(query_bucket(find_bucket(\"aw-watcher-afk_\")));",
		"not_afk = filter_keyvals(afk, \"status\", [\"not-afk\"]);",
		"events = filter_period_intersect(window, not_afk);"
	]
	+ (if $classes == [] then [] else [
		"events = categorize(events, \($classes | tojson));",
		"uncategorized = filter_keyvals(events, \"$category\", [[\"Uncategorized\"]]);"
	] end)
	+ ["RETURN = {" + ([
		"\"duration\": sum_durations(events)",
		"\"apps\": sort_by_duration(merge_events_by_keys(events, [\"app\"]))",
		(select($classes != []) | (
			"\"categories\": sort_by_duration(merge_events_by_keys(events, [\"$category\"]))",
			"\"uncategorized_titles\": sort_by_duration(merge_events_by_keys(uncategorized, [\"app\", \"title\"]))",
			"\"uncategorized_urls\": sort_by_duration(merge_events_by_keys(uncategorized, [\"url\"]))")),
		(select($with_events) | "\"events\": sort_by_timestamp(events)")
	] | join(", ")) + "};"];

# Durations summed per key f, largest first, as [{key, seconds}].
def total_by(f):
	group_by(f) | map({key: (.[0] | f), seconds: (map(.duration) | add | round)}) | sort_by(-.seconds);

# The lowercased host of a web (http or https) URL, or nothing for any other
# URL, such as about:blank, chrome://newtab/ or a file:// page, whose "host"
# is not a site the user visited.
def url_host:
	strings | capture("^[Hh][Tt][Tt][Pp][Ss]?://([^@/?#]*@)?(?<host>[^:/?#]+)") | .host | ascii_downcase;

def magnitude: if . < 0 then -. else . end;

# The change from the period before per key, largest first, leaving out the
# keys that did not change: [{key, seconds, previous_seconds, delta_seconds}].
# $now and $before are total_by results.
def changes($now; $before; $top):
	[($now[] | {key, seconds, previous_seconds: 0}), ($before[] | {key, seconds: 0, previous_seconds: .seconds})]
	| group_by(.key)
	| map({key: .[0].key, seconds: (map(.seconds) | add), previous_seconds: (map(.previous_seconds) | add)}
		| .delta_seconds = .seconds - .previous_seconds | select(.delta_seconds != 0))
	| sort_by(-(.delta_seconds | magnitude)) | .[:$top];

def ratio($part; $whole): if $whole > 0 then [$part / $whole, 1] | min * 1000 | round / 1000 else 0 end;

# A server timestamp, "2026-12-28T01:30:00.250000+00:00" or with Z, -> seconds
# since the epoch.
def epoch:
	capture("^(?<t>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(?<f>\\.[0-9]+)?(?<z>Z|[+-][0-9]{2}:?[0-9]{2})$")
	| (.t + "Z" | fromdate) + ("0" + (.f // "") | tonumber) - (if .z == "Z" then 0 else .z | offset_seconds end);

# Local seconds, epoch seconds shifted by the UTC offset, read as clock times.
def clock: floor | strftime("%H:%M");
def local_minute: floor | strftime("%Y-%m-%dT%H:%M");

# The events of a day as spans in local seconds: [{s, e, app, key}], key
# being the category when the events have one, else the app. Uncategorized
# events keep their app as the key, since moving between unrelated apps is
# no focus.
def spans($offset):
	map((.timestamp | epoch + $offset) as $s | (.data.app // "") as $app | {
		s: $s,
		e: ($s + .duration),
		app: $app,
		key: (.data["$category"] // ["Uncategorized"] | if . == ["Uncategorized"] then $app else join(" > ") end)
	});

# Consecutive spans with the same f and less than $gap seconds between them
# merged into runs: [{v, s, e, seconds}], seconds being the time spent.
def runs(f; $gap):
	reduce .[] as $x ([];
		($x | f) as $v
		| if length > 0 and .[-1].v == $v and $x.s - .[-1].e < $gap
		  then .[-1].e = $x.e | .[-1].seconds += $x.e - $x.s
		  else . + [{v: $v, s: $x.s, e: $x.e, seconds: ($x.e - $x.s)}] end);

# The focus blocks of a day: runs of one key that nothing breaks for $gap
# seconds or more, at least $min seconds from start to end: [{key, s, e}].
# Another key is a break once its runs reach $gap seconds past the block, or
# once one of its runs is longer than the key of the block has held so far,
# so a block goes to the key that takes the time, not to one that opened it.
# The key has to hold $share of the block, so going back and forth between
# two keys in short stays makes no block.
def focus_blocks($min; $gap; $share):
	runs(.key; $gap)
	| reduce .[] as $r ({done: [], cur: null};
		if .cur == null then .cur = {key: $r.v, s: $r.s, e: $r.e, held: $r.seconds}
		elif $r.v == .cur.key and $r.s - .cur.e < $gap then .cur.e = $r.e | .cur.held += $r.seconds
		elif $r.v != .cur.key and $r.e - .cur.e < $gap and $r.seconds <= .cur.held then .
		else .done += [.cur] | .cur = {key: $r.v, s: $r.s, e: $r.e, held: $r.seconds} end)
	| .done + [.cur | values] | map(select(.e - .s >= $min and .held >= $share * (.e - .s)) | {key, s, e});

# The apps of short stays that interrupt another app: a run of under $gap
# seconds right between two runs of one other app, one of them $gap seconds
# or longer. Input: a day of spans.
def interruptions($gap):
	runs(.app; $gap) as $r
	| [range(1; ($r | length) - 1) as $i
		| select($r[$i].seconds < $gap and $r[$i - 1].v == $r[$i + 1].v
			and ([$r[$i - 1].seconds, $r[$i + 1].seconds] | max) >= $gap
			and $r[$i].s - $r[$i - 1].e < $gap and $r[$i + 1].s - $r[$i].e < $gap)
		| $r[$i].v];

# {s, e} in local seconds split at each hour: [{hour, weekday, seconds}],
# weekday 0 for Sunday (1970-01-01 was a Thursday).
def hour_pieces:
	.s as $s | .e as $e
	| [range($s / 3600 | floor; $e / 3600 | ceil) as $h
		| {hour: ($h % 24), weekday: ((($h / 24 | floor) + 4) % 7),
		   seconds: (([$e, ($h + 1) * 3600] | min) - ([$s, $h * 3600] | max))}
		| select(.seconds > 0)];

# Hour pieces outside working hours, as {weekday_seconds, weekend_seconds}.
def overtime($start; $end): {
	weekday_seconds: (map(select(.weekday >= 1 and .weekday <= 5 and (.hour < $start or .hour >= $end)) | .seconds) | add // 0 | round),
	weekend_seconds: (map(select(.weekday == 0 or .weekday == 6) | .seconds) | add // 0 | round)
};

# What a day query result gives from its events.
def day_events($offset; $min; $gap; $share):
	(.events // [] | spans($offset)) as $spans
	| ($spans | focus_blocks($min; $gap; $share)) as $blocks
	| {
		first_active: (if $spans == [] then null else $spans[0].s | clock end),
		last_active: (if $spans == [] then null else $spans | map(.e) | max | clock end),
		pieces: [$spans[] | hour_pieces[]],
		focus_pieces: [$blocks[] | hour_pieces[]],
		blocks: $blocks,
		switches: ([range(1; $spans | length) as $i | select($spans[$i].app != $spans[$i - 1].app)] | length),
		short_stays: ($spans | interruptions($gap))
	};

# Focus over the day_events of a period with $total active seconds.
def focus_summary($total):
	[.[].blocks[]] as $blocks
	| ($blocks | map(.e - .s) | add // 0) as $seconds
	| (map(.switches) | add // 0) as $switches
	| {
		blocks: ($blocks | length),
		seconds: ($seconds | round),
		ratio: ratio($seconds; $total),
		switches_per_hour: (if $total > 0 then $switches / ($total / 3600) * 10 | round / 10 else 0 end)
	};
'

while (($# > 0)); do
	case $1 in
	--input)
		(($# >= 2)) || bad_usage "$1 に値がありません"
		input=$2
		shift 2
		;;
	--print-query)
		print_query=true
		shift
		;;
	-h | --help)
		usage
		exit 0
		;;
	-*) bad_usage "不明なオプションです: $1" ;;
	*)
		dates+=("$1")
		shift
		;;
	esac
done

# ${dates[@]+...} keeps an empty array from failing set -u on bash before 4.4.
dates_json=$(jq -cn '$ARGS.positional' --args ${dates[@]+"${dates[@]}"})
problem=$(jq -nr --argjson dates "${dates_json}" "${JQ_LIB}"'check_dates($dates)')
[[ -z ${problem} ]] || bad_usage "${problem}"
[[ -n ${input} ]] || bad_usage "--input で応答の JSON を渡してください"

if ! saved=$(jq -ce 'objects' "${input}" 2>&1); then
	fail "入力を JSON のオブジェクトとして読めませんでした: ${saved}"
fi
jq -e '.settings | . == null or type == "object"' >/dev/null <<<"${saved}" ||
	fail "settings が JSON のオブジェクトではありません"
jq -e '.now == null or ((.now | try fromdate catch null) | type == "number")' >/dev/null <<<"${saved}" ||
	fail "now が UTC の ISO 8601（例: 2026-12-30T01:00:00Z）ではありません"
settings=$(jq -c '.settings // {}' <<<"${saved}")
now=$(jq '.now // empty | fromdate' <<<"${saved}")
now=${now:-$(date +%s)}
offset=$(date +%z)

period=$(jq -c --argjson now "${now}" --arg offset "${offset}" --argjson dates "${dates_json}" \
	"${JQ_LIB}"'period($now; $offset; $dates)' <<<"${settings}")
day_count=$(jq '.days | length' <<<"${period}")
with_events=false
((day_count <= EVENTS_MAX_DAYS)) && with_events=true

body=$(jq -cn --argjson period "${period}" --argjson settings "${settings}" --argjson with_events "${with_events}" \
	"${JQ_LIB}"'{
		timeperiods: [$period.previous_days[], $period.days[] | "\(.start)/\(.end)"],
		query: query_lines($settings | query_classes; $with_events)
	}')
if [[ ${print_query} == true ]]; then
	jq . <<<"${body}"
	exit 0
fi

# The query results go to jq on stdin, not as arguments: with the events they
# can run to tens of megabytes, past the limit on the size of arguments.
jq -e --argjson n "$((day_count * 2))" '.query | type == "array" and length == $n and all(type == "object")' >/dev/null <<<"${saved}" ||
	fail "クエリの結果が前期間と期間の日数（$((day_count * 2)) 日）分の配列ではありません"

jq --argjson period "${period}" --argjson top "${TOP}" --argjson interrupters_top "${INTERRUPTERS_TOP}" \
	--argjson work_start "${WORK_START}" --argjson work_end "${WORK_END}" \
	--argjson focus_min "${FOCUS_MIN}" --argjson gap_max "${GAP_MAX}" --argjson focus_share "${FOCUS_SHARE}" \
	--argjson with_events "${with_events}" --arg offset "${offset}" \
	"${JQ_LIB}"'
	($period.days | length) as $n
	| .query[:$n] as $before
	| .query[$n:] as $results
	| ($results | map(.duration) | add // 0) as $total
	| ($before | map(.duration) | add // 0) as $before_total
	| ($offset | offset_seconds) as $offset_seconds
	| (if $with_events then $results | map(day_events($offset_seconds; $focus_min; $gap_max; $focus_share)) else null end) as $events
	| (if $with_events then $before | map(day_events($offset_seconds; $focus_min; $gap_max; $focus_share)) else null end) as $before_events
	| (.query | any(has("categories"))) as $categorized
	| def per_category: [.[] | .categories // [] | .[]] | total_by(.data["$category"] | join(" > "));
	{
		period: {start: $period.days[0].start, end: $period.days[-1].end},
		previous_period: {start: $period.previous_days[0].start, end: $period.previous_days[-1].end},
		start_of_day: $period.start_of_day,
		work_hours: {start: ($work_start | hour_label), end: ($work_end | hour_label)},
		total: {
			seconds: ($total | round),
			previous_seconds: ($before_total | round),
			delta_seconds: (($total | round) - ($before_total | round))
		},
		days: [range($n) as $i | ($events // [] | .[$i]) as $day | {
			date: $period.days[$i].date,
			weekday: ($period.days[$i].date | gsub("-"; "") | weekday_name),
			seconds: ($results[$i].duration | round),
			first_active: $day.first_active,
			last_active: $day.last_active,
			overtime_seconds: (if $day then $day.pieces | overtime($work_start; $work_end) | .weekday_seconds + .weekend_seconds else null end),
			focus_seconds: (if $day then $day.blocks | map(.e - .s) | add // 0 | round else null end),
			switches: $day.switches
		}],
		focus: (if $with_events then
			($events | focus_summary($total)) + {
				longest: ([$events[].blocks[]] | max_by(.e - .s)
					| if . == null then null else {key, start: (.s | local_minute), seconds: (.e - .s | round)} end),
				interrupters: ([$events[].short_stays[]] | group_by(.) | map({app: .[0], count: length}) | sort_by(-.count) | .[:$interrupters_top]),
				previous: ($before_events | focus_summary($before_total))
			}
			else null end),
		hours: (if $with_events then
			[$events[].pieces[]] as $pieces | [$events[].focus_pieces[]] as $focus_pieces
			| [range(24) as $h | {
				hour: $h,
				seconds: ([$pieces[] | select(.hour == $h) | .seconds] | add // 0 | round),
				focus_seconds: ([$focus_pieces[] | select(.hour == $h) | .seconds] | add // 0 | round)
			}]
			else null end),
		overtime: (if $with_events then [$events[].pieces[]] | overtime($work_start; $work_end) else null end),
		changes: {
			apps: (changes($results | [.[].apps[]] | total_by(.data.app); $before | [.[].apps[]] | total_by(.data.app); $top)
				| map({app: .key, seconds, previous_seconds, delta_seconds})),
			categories: (if $categorized then
				changes($results | per_category; $before | per_category; $top)
				| map({category: .key, seconds, previous_seconds, delta_seconds})
				else null end)
		},
		uncategorized: (if $categorized then
			([$results[] | .categories // [] | .[] | select(.data["$category"] == ["Uncategorized"]) | .duration] | add // 0) as $seconds
			| {
				seconds: ($seconds | round),
				ratio: ratio($seconds; $total),
				titles: ([$results[] | .uncategorized_titles // [] | .[]] | total_by([.data.app, .data.title])
					| map({app: .key[0], title: .key[1], seconds}) | .[:$top]),
				domains: ([$results[] | .uncategorized_urls // [] | .[] | {duration, host: (.data.url | url_host)}]
					| total_by(.host) | map({domain: .key, seconds}) | .[:$top])
			}
			else null end)
	}' <<<"${saved}"
