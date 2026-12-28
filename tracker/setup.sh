#!/bin/bash

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SUPPORTED_TRACKERS=(activitywatch)

# get_tracker_config <tracker>
# Prints the tracker's config directory, its modules (space-separated), each
# of which reads <config directory>/<module>/<module>.toml, and its Homebrew
# cask, one per line.
get_tracker_config() {
	local tracker_name=$1
	case "${tracker_name}" in
	activitywatch)
		echo "${HOME}/Library/Application Support/activitywatch"
		echo "aw-qt aw-server aw-watcher-window aw-watcher-afk"
		echo "activitywatch"
		;;
	*)
		echo ""
		echo ""
		echo ""
		;;
	esac
}

show_tracker_usage() {
	echo "Usage: $0 [OPTIONS]"
	echo ""
	echo "OPTIONS:"
	echo "  -t, --tracker TRACKER      Specify tracker (activitywatch, default: every"
	echo "                             tracker whose Homebrew cask is installed)"
	echo "  -h, --help                 Show this help"
	echo ""
	echo "Examples:"
	echo "  $0                         # Link config for every installed tracker"
	echo "  $0 --tracker activitywatch # Link ActivityWatch config"
	echo "  $0 -t activitywatch        # Link ActivityWatch config (short)"
}

link_tracker_config() {
	local tracker_name=$1
	local config_path=$2
	local modules=$3
	local module module_path

	printf "\n\033[1;36m=== Linking config to %s ===\033[0m\n" "${tracker_name}"

	for module in ${modules}; do
		module_path="${config_path}/${module}"
		if [[ ! -d "${module_path}" ]]; then
			printf "\033[1;33m⚠ Directory does not exist. Creating: %s\033[0m\n" "${module_path}"
			mkdir -p "${module_path}"
		fi

		ln -fsvn "${SCRIPT_DIR}/${module}.toml" "${module_path}/${module}.toml"
	done
}

setup_tracker() {
	local tracker_name=$1
	local config_path
	local modules
	{
		read -r config_path
		read -r modules
	} < <(get_tracker_config "${tracker_name}" || true)

	if [[ -z "${config_path}" ]]; then
		printf "\033[1;31m✗ Unknown tracker: %s\033[0m\n" "${tracker_name}"
		printf "\033[1;33mAvailable trackers: %s\033[0m\n" "${SUPPORTED_TRACKERS[*]}"
		return 1
	fi

	link_tracker_config "${tracker_name}" "${config_path}" "${modules}"
}

# detect_installed_trackers
# Fills INSTALLED_TRACKERS with every supported tracker whose Homebrew cask
# is installed, printing a line for each tracker.
detect_installed_trackers() {
	local tracker config cask
	INSTALLED_TRACKERS=()
	printf "\n\033[1;36m=== Detecting installed trackers via Homebrew ===\033[0m\n"
	if ! command -v brew >/dev/null 2>&1; then
		printf "\033[1;31m✗ brew not found, so installed trackers cannot be detected. Specify one with -t <tracker> (%s)\033[0m\n" "${SUPPORTED_TRACKERS[*]}"
		return 1
	fi
	for tracker in "${SUPPORTED_TRACKERS[@]}"; do
		# The cask is the last line of the tracker's config.
		config=$(get_tracker_config "${tracker}")
		cask=${config##*$'\n'}
		if brew list --cask "${cask}" >/dev/null 2>&1; then
			printf "\033[1;32m✓ Detected %s (cask %s)\033[0m\n" "${tracker}" "${cask}"
			INSTALLED_TRACKERS+=("${tracker}")
		else
			printf "\033[1;33m- Skipped %s: cask %s not installed\033[0m\n" "${tracker}" "${cask}"
		fi
	done
}

TRACKER=""

while [[ $# -gt 0 ]]; do
	case "$1" in
	--help | -h)
		show_tracker_usage
		exit 0
		;;
	--tracker | -t)
		if [[ -z "$2" || "$2" == -* ]]; then
			echo "Error: --tracker requires an argument"
			show_tracker_usage
			exit 1
		fi
		TRACKER="$2"
		shift 2
		;;
	*)
		echo "Unknown option: $1"
		show_tracker_usage
		exit 1
		;;
	esac
done

if [[ -n "${TRACKER}" ]]; then
	setup_tracker "${TRACKER}"
	exit
fi

detect_installed_trackers || exit 1
if ((${#INSTALLED_TRACKERS[@]} == 0)); then
	printf "\033[1;33m⚠ No supported tracker is installed via Homebrew. Nothing to set up\033[0m\n"
	exit 0
fi
status=0
for tracker in "${INSTALLED_TRACKERS[@]}"; do
	setup_tracker "${tracker}" || status=1
done
exit "${status}"
