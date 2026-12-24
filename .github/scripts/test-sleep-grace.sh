#!/bin/bash
# Feed fixed Stop hook inputs to genai/hooks/sleep-grace.sh and check which
# caffeinate it starts, keeps and kills.
# Usage: bash .github/scripts/test-sleep-grace.sh
set -u

root=$(git rev-parse --show-toplevel) || exit 1
HOOK="${root}/genai/hooks/sleep-grace.sh"
# Left to the OS to clear, since a recursive rm is not used in scripts here.
WORK=$(mktemp -d "${TMPDIR:-/tmp}/test-sleep-grace.XXXXXX")
export CLAUDE_SLEEP_GRACE_DIR="${WORK}/state/grace"
unset CLAUDE_SLEEP_GRACE_SECONDS
FAILED=0
PASSED=0

# A fake caffeinate. It logs "<pid> <args>" and then becomes a bash named
# caffeinate that waits on a FIFO nobody writes to, so the hook's check that a
# recorded PID still belongs to caffeinate is exercised: exec keeps the PID
# the hook recorded, and the name "ps -o comm=" shows comes from argv[0] on
# macOS, set by "exec -a", and from the file run on Linux, a link named
# caffeinate. A bash script left running would show as bash, a copy of a
# binary is killed by code signing on macOS, and a link to sleep exits at once
# on Ubuntu 26.04, whose uutils sleep refuses to run under another name.
CAFFEINATE_DIR="${WORK}/caffeinate-bin"
export CAFFEINATE_STUB_LOG="${WORK}/caffeinate.log"
export CAFFEINATE_STUB_BASH="${WORK}/stub-bin/caffeinate"
export CAFFEINATE_STUB_FIFO="${WORK}/caffeinate.fifo"
mkdir -p "${CAFFEINATE_DIR}" "${CAFFEINATE_STUB_BASH%/*}"
bash_path=$(command -v bash) || exit 1
ln -s "${bash_path}" "${CAFFEINATE_STUB_BASH}"
mkfifo "${CAFFEINATE_STUB_FIFO}" || exit 1
: >"${CAFFEINATE_STUB_LOG}"
# Opened read-write so the open does not wait for a writer, and read -t ends
# the wait after the 300 seconds a sleep 300 used to.
cat >"${CAFFEINATE_DIR}/caffeinate" <<'EOF'
#!/bin/bash
printf '%s %s\n' "$$" "$*" >>"${CAFFEINATE_STUB_LOG}"
exec -a caffeinate "${CAFFEINATE_STUB_BASH}" -c 'read -r -t 300 <>"${CAFFEINATE_STUB_FIFO}"'
EOF
chmod +x "${CAFFEINATE_DIR}/caffeinate"

# A fake pmset printing whatever a case puts in PMSET_STUB_OUTPUT, in place of
# the real "pmset -g", whose sleep setting differs between Macs and sources.
PMSET_DIR="${WORK}/pmset-bin"
export PMSET_STUB_OUTPUT="${WORK}/pmset.out"
mkdir -p "${PMSET_DIR}"
cat >"${PMSET_DIR}/pmset" <<'EOF'
#!/bin/bash
cat "${PMSET_STUB_OUTPUT}"
EOF
chmod +x "${PMSET_DIR}/pmset"

# pmset_sleep <minutes>
# Makes the fake pmset report that system sleep setting, as "pmset -g" prints
# it, among the neighbouring settings whose names also end in sleep.
pmset_sleep() {
	printf '%s\n' \
		'Currently in use:' \
		' Sleep On Power Button 1' \
		' disksleep            180' \
		" sleep                $1 (sleep prevented by caffeinate, powerd)" \
		' displaysleep         10' >"${PMSET_STUB_OUTPUT}"
}

# Real caffeinate and pmset live in /usr/bin, so a case that needs one of them
# missing runs on a PATH of links to only the tools the hook uses.
TOOLS_DIR="${WORK}/tools-bin"
mkdir -p "${TOOLS_DIR}"
for tool in awk bash cat jq kill mkdir mktemp mv nohup ps rm sleep; do
	tool_path=$(command -v "${tool}") && [[ "${tool_path}" == /* ]] &&
		ln -s "${tool_path}" "${TOOLS_DIR}/${tool}"
done
BASE_PATH="${PATH}"
PATH="${PMSET_DIR}:${CAFFEINATE_DIR}:${BASE_PATH}"

# Every process the cases start is killed on exit, the stubs and the decoy.
OTHER_PIDS=()
cleanup() {
	local pid
	while read -r pid _; do
		kill "${pid}" 2>/dev/null
	done <"${CAFFEINATE_STUB_LOG}"
	for pid in "${OTHER_PIDS[@]}"; do
		kill "${pid}" 2>/dev/null
	done
}
trap cleanup EXIT

pass() {
	PASSED=$((PASSED + 1))
}

fail() {
	FAILED=$((FAILED + 1))
	printf 'FAIL: %s\n  %s\n' "$1" "$2"
}

# expect_eq <name> <want> <got>
expect_eq() {
	if [[ "$3" == "$2" ]]; then
		pass
	else
		fail "$1" "want '$2', got '$3'"
	fi
}

# stubs_started
# Prints how many caffeinate stubs have started, counted without wc, which the
# PATH of a case with no caffeinate or pmset lacks.
stubs_started() {
	local count=0
	while read -r _; do
		count=$((count + 1))
	done <"${CAFFEINATE_STUB_LOG}"
	echo "${count}"
}

# run_hook <input>
# Runs the hook on input, leaving its stdout in OUTPUT, its exit code in RC,
# and the number of caffeinate stubs started before it in LOG_BEFORE.
run_hook() {
	LOG_BEFORE=$(stubs_started)
	OUTPUT=$(printf '%s' "$1" | bash "${HOOK}")
	RC=$?
}

# pid_of <session_id>
# Prints the PID the hook recorded for the session, or nothing.
pid_of() {
	cat "${CLAUDE_SLEEP_GRACE_DIR}/$1.pid" 2>/dev/null || true
}

# stub_args <pid>
# Waits up to 5 seconds for the stub with that PID to log, then prints its
# args. Prints nothing for an empty PID.
stub_args() {
	local i line
	[[ -n "$1" ]] || return 0
	for ((i = 0; i < 50; i++)); do
		line=$(grep "^$1 " "${CAFFEINATE_STUB_LOG}")
		if [[ -n "${line}" ]]; then
			printf '%s\n' "${line#* }"
			return 0
		fi
		sleep 0.1
	done
}

# alive <pid>
# Prints "alive" or "dead", waiting up to 2 seconds for a killed PID to go.
# Prints nothing for an empty PID.
alive() {
	local i
	[[ -n "$1" ]] || return 0
	for ((i = 0; i < 20; i++)); do
		if ! kill -0 "$1" 2>/dev/null; then
			echo dead
			return 0
		fi
		sleep 0.1
	done
	echo alive
}

# expect_started <name> <session_id> <want args>
# Checks the hook exited 0 silently and the session's recorded caffeinate
# runs with those args. Leaves its PID in STARTED_PID.
expect_started() {
	local args state
	expect_eq "$1: exit code" 0 "${RC}"
	expect_eq "$1: prints nothing" "" "${OUTPUT}"
	STARTED_PID=$(pid_of "$2")
	args=$(stub_args "${STARTED_PID}")
	state=$(alive "${STARTED_PID}")
	expect_eq "$1: args" "$3" "${args}"
	expect_eq "$1: running" alive "${state}"
}

# expect_nothing_started <name> <session_id> <recorded pid>
# Checks the hook exited 0 silently, left the session's PID file as it was
# (recorded pid, or none), and no caffeinate logged within half a second.
expect_nothing_started() {
	local recorded after
	expect_eq "$1: exit code" 0 "${RC}"
	expect_eq "$1: prints nothing" "" "${OUTPUT}"
	recorded=$(pid_of "$2")
	expect_eq "$1: PID file unchanged" "$3" "${recorded}"
	sleep 0.5
	after=$(stubs_started)
	expect_eq "$1: no caffeinate started" "${LOG_BEFORE}" "${after}"
}

# 1. The main agent's Stop keeps the Mac awake as long as its sleep setting.
pmset_sleep 15
run_hook '{"session_id":"s15"}'
expect_started "pmset sleep 15" s15 "-i -t 900"

pmset_sleep 10
run_hook '{"session_id":"s10"}'
expect_started "pmset sleep 10" s10 "-i -t 600"

# Without a sleep setting to read, it falls back to 15 minutes.
printf 'pmset: garbage\n sleep never\n' >"${PMSET_STUB_OUTPUT}"
run_hook '{"session_id":"garbage"}'
expect_started "pmset garbage" garbage "-i -t 900"

PATH="${CAFFEINATE_DIR}:${TOOLS_DIR}" run_hook '{"session_id":"nopmset"}'
expect_started "pmset missing" nopmset "-i -t 900"

# CLAUDE_SLEEP_GRACE_SECONDS wins over pmset when it is a positive integer.
pmset_sleep 10
CLAUDE_SLEEP_GRACE_SECONDS=60 run_hook '{"session_id":"env60"}'
expect_started "env 60" env60 "-i -t 60"
for value in abc 0 -5 ''; do
	CLAUDE_SLEEP_GRACE_SECONDS=${value} run_hook '{"session_id":"envbad"}'
	expect_started "env '${value}'" envbad "-i -t 600"
done

# 2. A later Stop of the same session replaces its caffeinate, while other
# sessions keep theirs.
pmset_sleep 15
first=$(pid_of s15)
other=$(pid_of s10)
run_hook '{"session_id":"s15"}'
expect_started "second stop" s15 "-i -t 900"
if [[ "${STARTED_PID}" != "${first}" ]]; then
	pass
else
	fail "second stop: a new process" "still PID ${first}"
fi
state=$(alive "${first}")
expect_eq "second stop: the first one is killed" dead "${state}"
state=$(alive "${other}")
expect_eq "second stop: another session's is kept" alive "${state}"

# 3. A recorded PID now held by something other than caffeinate, as after the
# grace ended and the PID was reused, is left alone.
sleep 300 &
decoy=$!
OTHER_PIDS+=("${decoy}")
printf '%s\n' "${decoy}" >"${CLAUDE_SLEEP_GRACE_DIR}/reused.pid"
run_hook '{"session_id":"reused"}'
expect_started "reused pid" reused "-i -t 900"
state=$(alive "${decoy}")
expect_eq "reused pid: the other process is kept" alive "${state}"

# 4. With sleep 0 the Mac never idle-sleeps, so the session's caffeinate is
# stopped and none started.
pmset_sleep 0
previous=$(pid_of s10)
run_hook '{"session_id":"s10"}'
expect_nothing_started "pmset sleep 0" s10 "${previous}"
state=$(alive "${previous}")
expect_eq "pmset sleep 0: the previous one is killed" dead "${state}"
pmset_sleep 15

# 5. Inputs the hook leaves alone, with a running caffeinate to keep.
run_hook '{"session_id":"keep"}'
expect_started "keep" keep "-i -t 900"
kept=${STARTED_PID}

run_hook '{"session_id":"keep","agent_id":"a1"}'
expect_nothing_started "subagent" keep "${kept}"

run_hook '{"session_id":"keep","stop_hook_active":true}'
expect_nothing_started "stop hook active" keep "${kept}"

PATH="${PMSET_DIR}:${TOOLS_DIR}" run_hook '{"session_id":"keep"}'
expect_nothing_started "caffeinate missing" keep "${kept}"

state=$(alive "${kept}")
expect_eq "left alone: caffeinate kept" alive "${state}"

# A session ID that is not a plain name writes nothing outside the directory.
run_hook '{"session_id":"../escaped"}'
expect_nothing_started "bad session id" ../escaped ""
if [[ -e "${CLAUDE_SLEEP_GRACE_DIR%/*}/escaped.pid" ]]; then
	fail "bad session id: nothing beside the directory" "found escaped.pid"
else
	pass
fi

run_hook '{}'
expect_nothing_started "no session id" "" ""

printf '%d passed, %d failed\n' "${PASSED}" "${FAILED}"
((FAILED == 0))
