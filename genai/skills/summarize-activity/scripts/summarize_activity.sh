#!/bin/bash
# Summarize a period of ActivityWatch data as JSON: active (not AFK) time per
# day, and the apps, window titles, web domains and categories that took it.
# Domains come from the url that the macOS window watcher adds to the window
# events of a supported browser (Chrome, Safari, Arc, Brave and others).
# It never talks to the server: fetch_activity.sh, the one command of the
# skill run outside the sandbox, fetches the responses and pipes them in, and
# the tests pass saved ones.
# Usage: summarize_activity.sh [YYYYMMDD [YYYYMMDD]] --input <file|-> [--print-query]
#   (no date):     the 7 days ending today.
#   YYYYMMDD:      the 7 days ending that day.
#   YYYYMMDD YYYYMMDD: the days from the first through the second, both
#                  included, at most 366 days.
#   --input:       the responses, from a file or - for stdin: a JSON object
#                  {"settings": <GET /api/0/settings>, "query":
#                  <POST /api/0/query/, one result per day>, "now": "<UTC
#                  ISO 8601 time pinning today>"}. Only settings is read with
#                  --print-query.
#   --print-query: print the request body for /api/0/query/ and stop.
# Days start at the startOfDay setting of ActivityWatch, in the local time
# zone, whose UTC offset is read once from `date +%z`; a period across a
# daylight saving change is off by that hour on one side.
# Exit codes: 1 when the input cannot be read or summarized, 2 for bad usage.
# shellcheck disable=SC2016 # the single-quoted strings are jq programs, expanded by jq
set -euo pipefail

TOP=10
input=
dates=()
print_query=false

usage() {
	echo "usage: $0 [YYYYMMDD [YYYYMMDD]] --input <file|-> [--print-query]" >&2
}

# fail <message> — reports why the input could not be summarized and exits 1.
fail() {
	printf 'summarize_activity.sh: %s\n' "$1" >&2
	exit 1
}

# Any other failing command, such as jq on input of an unexpected shape.
trap 'fail "集計に失敗しました（${BASH_SOURCE[0]##*/} の ${LINENO} 行目）"' ERR

# bad_usage <message> — reports a usage error and exits 2.
bad_usage() {
	printf 'summarize_activity.sh: %s\n' "$1" >&2
	usage
	exit 2
}

# The jq functions shared by every step.
JQ_LIB='
# "+0900" -> 32400
def offset_seconds:
	capture("^(?<sign>[+-])(?<h>[0-9]{2})(?<m>[0-9]{2})$")
	| ((.h | tonumber) * 3600 + (.m | tonumber) * 60) * (if .sign == "-" then -1 else 1 end);

# "+0900" -> "+09:00"
def offset_label: .[0:3] + ":" + .[3:5];

# startOfDay as "HH:MM", or "00:00" when unset or malformed.
def start_of_day:
	if type == "string" and test("^([01][0-9]|2[0-3]):[0-5][0-9]$") then . else "00:00" end;

def hhmm_seconds: split(":") | (.[0] | tonumber) * 3600 + (.[1] | tonumber) * 60;

# A real date: strptime refuses month 13, and the round trip refuses Feb 30.
def valid_date: test("^[0-9]{8}$") and ((try (strptime("%Y%m%d") | mktime | strftime("%Y%m%d")) catch "") == .);

# "YYYYMMDD" -> days since 1970-01-01.
def day_number: strptime("%Y%m%d") | mktime / 86400 | floor;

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

# The period as {start_of_day, days: [{date, start, end}]}, start and end being
# ISO 8601 with the offset. Input: the settings. With no date it is the 7 days
# ending today, the day of $now that began at startOfDay; with one, the 7 days
# ending that day; with two, the days from the first through the second.
def period($now; $offset; $dates):
	(.startOfDay | start_of_day) as $sod
	| ($sod | hhmm_seconds) as $sod_seconds
	| ($offset | offset_label) as $label
	| (if ($dates | length) == 0 then ($now + ($offset | offset_seconds) - $sod_seconds) / 86400 | floor
	   else $dates[-1] | day_number end) as $last
	| (if ($dates | length) == 2 then $dates[0] | day_number else $last - 6 end) as $first
	| def iso: (. | strftime("%Y-%m-%dT%H:%M:%S")) + $label;
	{
		start_of_day: $sod,
		days: [range($first; $last + 1) | . * 86400 | {
			date: strftime("%Y-%m-%d"),
			start: (. + $sod_seconds | iso),
			end: (. + 86400 + $sod_seconds | iso)
		}]
	};

# The classes of the settings as the [[name...], rule] pairs categorize takes,
# leaving out "No rule" categories, which match nothing, and null fields.
def query_classes:
	[(.classes // [])[] | select(.rule.type != null and .rule.type != "none")
		| [.name, (.rule | with_entries(select(.value != null)))]];

# The query statements run once per day. "categories" is left out of RETURN
# without classes, which the summary then reports as null. "urls" comes from
# the window events themselves: on macOS the window watcher adds the front
# tab url to the events of a supported browser, and merge_events_by_keys
# drops the events of other apps, which have no url.
def query_lines($classes):
	[
		"window = flood(query_bucket(find_bucket(\"aw-watcher-window_\")));",
		"afk = flood(query_bucket(find_bucket(\"aw-watcher-afk_\")));",
		"not_afk = filter_keyvals(afk, \"status\", [\"not-afk\"]);",
		"events = filter_period_intersect(window, not_afk);"
	]
	+ (if $classes == [] then [] else ["events = categorize(events, \($classes | tojson));"] end)
	+ ["RETURN = {" + ([
		"\"duration\": sum_durations(events)",
		"\"apps\": sort_by_duration(merge_events_by_keys(events, [\"app\"]))",
		"\"titles\": sort_by_duration(merge_events_by_keys(events, [\"app\", \"title\"]))",
		"\"urls\": sort_by_duration(merge_events_by_keys(events, [\"url\"]))",
		(select($classes != []) | "\"categories\": sort_by_duration(merge_events_by_keys(events, [\"$category\"]))")
	] | join(", ")) + "};"];

# Durations summed per key f, largest first, as [{key, seconds}].
def total_by(f):
	group_by(f) | map({key: (.[0] | f), seconds: (map(.duration) | add | round)}) | sort_by(-.seconds);

# The lowercased host of a web (http or https) URL, or nothing for any other
# URL, such as about:blank, chrome://newtab/ or a file:// page, whose "host"
# is not a site the user visited.
def url_host:
	strings | capture("^[Hh][Tt][Tt][Pp][Ss]?://([^@/?#]*@)?(?<host>[^:/?#]+)") | .host | ascii_downcase;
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

body=$(jq -cn --argjson period "${period}" --argjson settings "${settings}" \
	"${JQ_LIB}"'{
		timeperiods: [$period.days[] | "\(.start)/\(.end)"],
		query: query_lines($settings | query_classes)
	}')
if [[ ${print_query} == true ]]; then
	jq . <<<"${body}"
	exit 0
fi

results=$(jq -c '.query' <<<"${saved}")
jq -e --argjson n "${day_count}" 'type == "array" and length == $n and all(type == "object")' >/dev/null <<<"${results}" ||
	fail "クエリの結果が期間の日数（${day_count} 日）分の配列ではありません"

jq -n --argjson period "${period}" --argjson results "${results}" --argjson top "${TOP}" \
	"${JQ_LIB}"'
	($results | map(.duration) | add // 0) as $total
	| {
		period: {start: $period.days[0].start, end: $period.days[-1].end},
		start_of_day: $period.start_of_day,
		total_seconds: ($total | round),
		days: ([$period.days, $results] | transpose | map({date: .[0].date, seconds: (.[1].duration | round)})),
		apps: ([$results[].apps[]] | total_by(.data.app) | map({app: .key, seconds}) | .[:$top]),
		titles: ([$results[].titles[]] | total_by([.data.app, .data.title])
			| map({app: .key[0], title: .key[1], seconds}) | .[:$top]),
		domains: ([$results[] | .urls // [] | .[] | {duration, host: (.data.url | url_host)}]
			| if . == [] then null else total_by(.host) | map({domain: .key, seconds}) | .[:$top] end),
		categories: (if any($results[]; has("categories")) then
				[$results[] | .categories // [] | .[]] | total_by(.data["$category"] | join(" > "))
				| map({category: .key, seconds, ratio: (if $total > 0 then .seconds / $total * 1000 | round / 1000 else 0 end)})
			else null end)
	}'
