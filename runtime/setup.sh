#!/bin/bash

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SUPPORTED_RUNTIMES=(mise)

get_runtime_config() {
	local runtime_name=$1
	case "${runtime_name}" in
	mise)
		echo "mise"
		echo "${HOME}/.config/mise"
		echo "mise"
		;;
	*)
		echo ""
		echo ""
		echo ""
		;;
	esac
}

show_runtime_usage() {
	echo "Usage: $0 [OPTIONS]"
	echo ""
	echo "OPTIONS:"
	echo "  -r, --runtime RUNTIME      Specify runtime (mise, default: every runtime"
	echo "                             whose Homebrew formula is installed)"
	echo "  -l, --link-config-only     Link config.toml only"
	echo "  -i, --install-plugins-only Install plugins only"
	echo "  (no option)                Execute both (default)"
	echo ""
	echo "Examples:"
	echo "  $0                         # Setup every installed runtime's config and plugins"
	echo "  $0 --runtime mise          # Setup mise config and plugins"
	echo "  $0 -r mise                 # Setup mise config and plugins (short)"
	echo "  $0 --link-config-only      # Link config.toml for every installed runtime"
	echo "  $0 -r mise -l              # Link mise config.toml only (short)"
	echo "  $0 --install-plugins-only  # Install plugins for every installed runtime"
	echo "  $0 -r mise -i              # Install mise plugins only (short)"
}

link_runtime_config() {
	local runtime_name=$1
	local config_path=$2

	printf "\n\033[1;36m=== Linking config to %s ===\033[0m\n" "${runtime_name}"

	if [[ ! -d "${config_path}" ]]; then
		printf "\033[1;33m⚠ Directory does not exist. Creating: %s\033[0m\n" "${config_path}"
		mkdir -p "${config_path}"
	fi

	ln -fsvn "${SCRIPT_DIR}/config.toml" "${config_path}/config.toml"
}

install_runtime_plugins() {
	local runtime_name=$1
	local command_name=$2

	printf "\n\033[1;36m=== Installing plugins to %s ===\033[0m\n" "${runtime_name}"
	if command -v "${command_name}" &>/dev/null; then
		"${command_name}" install
	else
		printf "\033[1;31m✗ %s command not found. Skipping plugins installation\033[0m\n" "${command_name}"
	fi
}

setup_runtime() {
	local runtime_name=$1
	local mode=$2
	local command_name
	local config_path
	{
		read -r command_name
		read -r config_path
	} < <(get_runtime_config "${runtime_name}" || true)

	if [[ -z "${config_path}" ]]; then
		printf "\033[1;31m✗ Unknown runtime: %s\033[0m\n" "${runtime_name}"
		printf "\033[1;33mAvailable runtimes: %s\033[0m\n" "${SUPPORTED_RUNTIMES[*]}"
		return 1
	fi

	case "${mode}" in
	link)
		link_runtime_config "${runtime_name}" "${config_path}"
		;;
	install)
		install_runtime_plugins "${runtime_name}" "${command_name}"
		;;
	*)
		link_runtime_config "${runtime_name}" "${config_path}"
		install_runtime_plugins "${runtime_name}" "${command_name}"
		;;
	esac
}

# detect_installed_runtimes
# Fills INSTALLED_RUNTIMES with every supported runtime whose Homebrew formula
# is installed, printing a line for each runtime.
detect_installed_runtimes() {
	local runtime config formula
	INSTALLED_RUNTIMES=()
	printf "\n\033[1;36m=== Detecting installed runtimes via Homebrew ===\033[0m\n"
	if ! command -v brew >/dev/null 2>&1; then
		printf "\033[1;31m✗ brew not found, so installed runtimes cannot be detected. Specify one with -r <runtime> (%s)\033[0m\n" "${SUPPORTED_RUNTIMES[*]}"
		return 1
	fi
	for runtime in "${SUPPORTED_RUNTIMES[@]}"; do
		# The formula is the last line of the runtime's config.
		config=$(get_runtime_config "${runtime}")
		formula=${config##*$'\n'}
		if brew list --formula "${formula}" >/dev/null 2>&1; then
			printf "\033[1;32m✓ Detected %s (formula %s)\033[0m\n" "${runtime}" "${formula}"
			INSTALLED_RUNTIMES+=("${runtime}")
		else
			printf "\033[1;33m- Skipped %s: formula %s not installed\033[0m\n" "${runtime}" "${formula}"
		fi
	done
}

RUNTIME=""
MODE="all"

while [[ $# -gt 0 ]]; do
	case "$1" in
	--help | -h)
		show_runtime_usage
		exit 0
		;;
	--runtime | -r)
		if [[ -z "$2" || "$2" == -* ]]; then
			echo "Error: --runtime requires an argument"
			show_runtime_usage
			exit 1
		fi
		RUNTIME="$2"
		shift 2
		;;
	--link-config-only | -l)
		MODE="link"
		shift
		;;
	--install-plugins-only | -i)
		MODE="install"
		shift
		;;
	*)
		echo "Unknown option: $1"
		show_runtime_usage
		exit 1
		;;
	esac
done

if [[ -n "${RUNTIME}" ]]; then
	setup_runtime "${RUNTIME}" "${MODE}"
	exit
fi

detect_installed_runtimes || exit 1
if ((${#INSTALLED_RUNTIMES[@]} == 0)); then
	printf "\033[1;33m⚠ No supported runtime is installed via Homebrew. Nothing to set up\033[0m\n"
	exit 0
fi
status=0
for runtime in "${INSTALLED_RUNTIMES[@]}"; do
	setup_runtime "${runtime}" "${MODE}" || status=1
done
exit "${status}"
