#!/bin/bash

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SUPPORTED_EDITORS=(vscode cursor)

get_editor_config() {
	local editor_name=$1
	case "${editor_name}" in
	vscode)
		echo "code"
		echo "${HOME}/Library/Application Support/Code/User"
		echo "visual-studio-code"
		;;
	cursor)
		echo "cursor"
		echo "${HOME}/Library/Application Support/Cursor/User"
		echo "cursor"
		;;
	*)
		echo ""
		echo ""
		echo ""
		;;
	esac
}

show_editor_usage() {
	echo "Usage: $0 [OPTIONS]"
	echo ""
	echo "OPTIONS:"
	echo "  -e, --editor EDITOR                Specify editor (vscode|cursor, default: every"
	echo "                                     editor whose Homebrew cask is installed)"
	echo "  -l, --link-settings-only           Link setting files only"
	echo "  -i, --install-extensions-only      Install extensions only"
	echo "  -u, --uninstall-unlisted-only      Uninstall unlisted extensions only"
	echo "  (no option)                        Execute all (default)"
	echo ""
	echo "Examples:"
	echo "  $0                                  # Setup every installed editor's settings and extensions"
	echo "  $0 --editor cursor                  # Setup Cursor settings and extensions"
	echo "  $0 -e vscode --link-settings-only   # Link VSCode setting files only"
	echo "  $0 -e cursor --install-extensions-only # Install Cursor extensions only"
	echo "  $0 -l                               # Link setting files for every installed editor"
	echo "  $0 -e cursor -i                     # Install Cursor extensions only (short)"
}

link_editor_config() {
	local editor_name=$1
	local settings_path=$2

	printf "\n\033[1;36m=== Linking config to %s ===\033[0m\n" "${editor_name}"

	# The editor creates this directory on its first launch, which may not
	# have happened yet on a new machine.
	if [[ ! -d "${settings_path}" ]]; then
		printf "\033[1;33m⚠ Directory does not exist. Creating: %s\033[0m\n" "${settings_path}"
		mkdir -p "${settings_path}"
	fi

	ln -fsvn "${SCRIPT_DIR}/settings.json" "${settings_path}/settings.json"
}

install_editor_extensions() {
	local editor_name=$1
	local command_name=$2

	printf "\n\033[1;36m=== Installing extensions to %s ===\033[0m\n" "${editor_name}"
	if command -v "${command_name}" &>/dev/null; then
		while read -r line; do
			[[ -z "${line}" ]] && continue
			"${command_name}" --install-extension "${line}"
		done <"${SCRIPT_DIR}/extensions"
	else
		printf "\033[1;31m✗ %s command not found. Skipping extensions\033[0m\n" "${command_name}"
	fi
}

uninstall_unlisted_extensions() {
	local editor_name=$1
	local command_name=$2

	printf "\n\033[1;36m=== Uninstalling unlisted extensions from %s ===\033[0m\n" "${editor_name}"
	if ! command -v "${command_name}" &>/dev/null; then
		printf "\033[1;31m✗ %s command not found. Skipping uninstall\033[0m\n" "${command_name}"
		return
	fi

	local extensions_file="${SCRIPT_DIR}/extensions"
	while read -r installed; do
		[[ -z "${installed}" ]] && continue
		if ! grep -qi "^${installed}$" "${extensions_file}"; then
			"${command_name}" --uninstall-extension "${installed}"
		fi
	done < <("${command_name}" --list-extensions || true)
}

setup_editor() {
	local editor_name=$1
	local mode=$2
	local command_name
	local settings_path
	{
		read -r command_name
		read -r settings_path
	} < <(get_editor_config "${editor_name}" || true)

	if [[ -z "${settings_path}" ]]; then
		printf "\033[1;31m✗ Unknown editor: %s\033[0m\n" "${editor_name}"
		printf "\033[1;33mAvailable editors: %s\033[0m\n" "${SUPPORTED_EDITORS[*]}"
		return 1
	fi

	case "${mode}" in
	link)
		link_editor_config "${editor_name}" "${settings_path}"
		;;
	install)
		install_editor_extensions "${editor_name}" "${command_name}"
		;;
	uninstall)
		uninstall_unlisted_extensions "${editor_name}" "${command_name}"
		;;
	*)
		link_editor_config "${editor_name}" "${settings_path}"
		install_editor_extensions "${editor_name}" "${command_name}"
		uninstall_unlisted_extensions "${editor_name}" "${command_name}"
		;;
	esac
}

# detect_installed_editors
# Fills INSTALLED_EDITORS with every supported editor whose Homebrew cask is
# installed, printing a line for each editor.
detect_installed_editors() {
	local editor config cask
	INSTALLED_EDITORS=()
	printf "\n\033[1;36m=== Detecting installed editors via Homebrew ===\033[0m\n"
	if ! command -v brew >/dev/null 2>&1; then
		printf "\033[1;31m✗ brew not found, so installed editors cannot be detected. Specify one with -e <editor> (%s)\033[0m\n" "${SUPPORTED_EDITORS[*]}"
		return 1
	fi
	for editor in "${SUPPORTED_EDITORS[@]}"; do
		# The cask is the last line of the editor's config.
		config=$(get_editor_config "${editor}")
		cask=${config##*$'\n'}
		if brew list --cask "${cask}" >/dev/null 2>&1; then
			printf "\033[1;32m✓ Detected %s (cask %s)\033[0m\n" "${editor}" "${cask}"
			INSTALLED_EDITORS+=("${editor}")
		else
			printf "\033[1;33m- Skipped %s: cask %s not installed\033[0m\n" "${editor}" "${cask}"
		fi
	done
}

EDITOR=""
MODE="all"

while [[ $# -gt 0 ]]; do
	case "$1" in
	--help | -h)
		show_editor_usage
		exit 0
		;;
	--editor | -e)
		if [[ -z "$2" || "$2" == -* ]]; then
			echo "Error: --editor requires an argument (vscode|cursor)"
			show_editor_usage
			exit 1
		fi
		EDITOR="$2"
		shift 2
		;;
	--link-settings-only | -l)
		MODE="link"
		shift
		;;
	--install-extensions-only | -i)
		MODE="install"
		shift
		;;
	--uninstall-unlisted-only | -u)
		MODE="uninstall"
		shift
		;;
	*)
		echo "Unknown option: $1"
		show_editor_usage
		exit 1
		;;
	esac
done

if [[ -n "${EDITOR}" ]]; then
	setup_editor "${EDITOR}" "${MODE}"
	exit
fi

detect_installed_editors || exit 1
if ((${#INSTALLED_EDITORS[@]} == 0)); then
	printf "\033[1;33m⚠ No supported editor is installed via Homebrew. Nothing to set up\033[0m\n"
	exit 0
fi
status=0
for editor in "${INSTALLED_EDITORS[@]}"; do
	setup_editor "${editor}" "${MODE}" || status=1
done
exit "${status}"
