#!/bin/bash

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SUPPORTED_AGENTS=(claude codex kiro agy)

get_agent_config() {
	local agent_name=$1
	case "${agent_name}" in
	claude)
		echo "claude"
		echo "${HOME}/.claude"
		echo "CLAUDE.md"
		echo "settings.json"
		echo "skills"
		echo "rules"
		echo "claude-code"
		;;
	codex)
		echo "codex"
		echo "${HOME}/.codex"
		echo "AGENTS.md"
		echo "config.toml"
		echo "skills"
		echo "rules"
		echo "codex"
		;;
	kiro)
		echo "kiro"
		echo "${HOME}/.kiro"
		echo "steering/AGENTS.md"
		echo "kiro_default.json"
		echo "skills"
		echo "steering"
		echo "kiro-cli"
		;;
	agy)
		echo "agy"
		echo "${HOME}/.gemini/config"
		echo "AGENTS.md"
		echo "agy_settings.json"
		echo "skills"
		echo "rules"
		echo "antigravity-cli"
		;;
	*)
		echo ""
		echo ""
		echo ""
		echo ""
		echo ""
		echo ""
		echo ""
		;;
	esac
}

show_agent_usage() {
	echo "Usage: $0 [OPTIONS]"
	echo ""
	echo "OPTIONS:"
	echo "  -a, --agent AGENT          Specify agent (claude, codex, kiro, agy, default:"
	echo "                             every agent whose Homebrew cask is installed)"
	echo "  -l, --link-files-only      Link configuration files only (no apm install)"
	echo "  -i, --install-apm-only     Install apm-managed skills only (no link)"
	echo "  (no option)                Execute all operations (default)"
	echo ""
	echo "Examples:"
	echo "  $0                         # Execute all operations for every installed agent"
	echo "  $0 --agent claude          # Execute all operations for Claude"
	echo "  $0 -a codex                # Execute all operations for Codex"
	echo "  $0 -a kiro                 # Execute all operations for Kiro"
	echo "  $0 -a agy                  # Execute all operations for Antigravity CLI"
	echo "  $0 -l                      # Link configuration files for every installed agent"
	echo "  $0 -a codex -l             # Link Codex configuration files only"
	echo "  $0 -a kiro -l              # Link Kiro configuration files only"
	echo "  $0 -a agy -l               # Link Antigravity CLI configuration files only"
	echo "  $0 -i                      # Install apm-managed skills only"
	echo "  $0 -a codex -i             # Install apm-managed skills only"
	echo "  $0 -a kiro -i              # Install apm-managed skills only"
}

# Copy rather than link ~/.codex/config.toml: Codex writes per-project trust
# entries ([projects.*]) and NUX tooltip counters back to it at runtime, which
# would land in the dotfiles source tree through a symlink. Only the part above
# the marker is managed here; everything below it stays machine-local.
sync_codex_config() {
	local source_file=$1
	local target_file=$2
	local marker="# --- dotfiles managed config end ---"
	local next_file

	if ! grep -Fxq "${marker}" "${source_file}"; then
		printf "\033[1;31m✗ Marker not found in source config: %s\033[0m\n" "${source_file}"
		return 1
	fi

	# Detach a pre-existing symlink so writes do not follow it back into the source tree.
	[[ -L "${target_file}" ]] && unlink "${target_file}"

	if [[ ! -f "${target_file}" ]]; then
		cp -fv "${source_file}" "${target_file}"
		return
	fi

	if ! grep -Fxq "${marker}" "${target_file}"; then
		cp -fv "${source_file}" "${target_file}"
		return
	fi

	if cmp -s \
		<(awk -v marker="${marker}" '$0 == marker { exit } { print }' "${source_file}" || true) \
		<(awk -v marker="${marker}" '$0 == marker { exit } { print }' "${target_file}" || true); then
		printf "%s is up to date above marker\n" "${target_file}"
		return
	fi

	next_file=$(mktemp "${target_file}.tmp.XXXXXX")
	{
		awk -v marker="${marker}" '$0 == marker { exit } { print }' "${source_file}"
		printf "%s\n" "${marker}"
		awk -v marker="${marker}" 'found { print } $0 == marker { found = 1 }' "${target_file}"
	} >"${next_file}"
	mv -f "${next_file}" "${target_file}"
	printf "%s updated above marker\n" "${target_file}"
}

link_agent_config() {
	local agent_name=$1
	local command_name=$2
	local config_path=$3
	local agents_filename=$4
	local main_settings_filename=$5
	local skills_path="${config_path}/$6"
	local rules_path="${config_path}/$7"
	local dir_path dir file

	printf "\n\033[1;36m=== Linking config to %s ===\033[0m\n" "${agent_name}"

	for dir_path in "${skills_path}" "${rules_path}"; do
		if [[ ! -d "${dir_path}" ]]; then
			printf "\033[1;33m⚠ Directory does not exist. Creating: %s\033[0m\n" "${dir_path}"
			mkdir -p "${dir_path}"
		fi
	done

	ln -fsvn "${SCRIPT_DIR}/AGENTS.md" "${config_path}/${agents_filename}"
	if [[ "${agent_name}" = "codex" ]]; then
		sync_codex_config "${SCRIPT_DIR}/${main_settings_filename}" "${config_path}/${main_settings_filename}"
	elif [[ "${agent_name}" = "kiro" ]]; then
		# Kiro agent config goes into ~/.kiro/agents/
		local agents_dir="${config_path}/agents"
		if [[ ! -d "${agents_dir}" ]]; then
			printf "\033[1;33m⚠ Directory does not exist. Creating: %s\033[0m\n" "${agents_dir}"
			mkdir -p "${agents_dir}"
		fi
		ln -fsvn "${SCRIPT_DIR}/${main_settings_filename}" "${agents_dir}/${main_settings_filename}"
	elif [[ "${agent_name}" = "agy" ]]; then
		# Antigravity CLI settings live under ~/.gemini/antigravity-cli/, while
		# global AGENTS.md, skills and rules live under ~/.gemini/config/.
		local cli_dir="${HOME}/.gemini/antigravity-cli"
		if [[ ! -d "${cli_dir}" ]]; then
			printf "\033[1;33m⚠ Directory does not exist. Creating: %s\033[0m\n" "${cli_dir}"
			mkdir -p "${cli_dir}"
		fi
		ln -fsvn "${SCRIPT_DIR}/${main_settings_filename}" "${cli_dir}/settings.json"
	else
		ln -fsvn "${SCRIPT_DIR}/${main_settings_filename}" "${config_path}/${main_settings_filename}"
		# Claude Code reads subagent definitions from ~/.claude/agents/.
		local agents_dir="${config_path}/agents"
		if [[ ! -d "${agents_dir}" ]]; then
			printf "\033[1;33m⚠ Directory does not exist. Creating: %s\033[0m\n" "${agents_dir}"
			mkdir -p "${agents_dir}"
		fi
		for file in "${SCRIPT_DIR}"/agents/*.md; do
			if [[ -f "${file}" ]]; then
				ln -fsvn "${file}" "${agents_dir}"
			fi
		done
	fi
	for dir in "${SCRIPT_DIR}"/skills/*/; do
		if [[ -d "${dir}" ]]; then
			ln -fsvn "${dir}" "${skills_path}"
		fi
	done
	for file in "${SCRIPT_DIR}"/rules/*; do
		if [[ -f "${file}" ]]; then
			ln -fsvn "${file}" "${rules_path}"
		fi
	done
}

install_agent_apm() {
	local agent_name=$1

	# NOTE: agent_name is used only for display purposes.
	# The actual deployment targets are controlled by the "targets" field in apm.yml,
	# not by the agent_name argument passed to this function.
	# To add or remove a target agent, edit genai/apm/apm.yml instead.
	printf "\n\033[1;36m=== Installing apm-managed skills (global) for %s ===\033[0m\n" "${agent_name}"
	if ! command -v apm >/dev/null 2>&1; then
		printf "\033[1;33m⚠ apm not installed — skipping external skills. Install via: mise install\033[0m\n"
		return
	fi
	# apm 0.29.1+ refuses to run when ~/.apm itself is a symlink (it writes a
	# lifecycle lock there). Keep ~/.apm a real directory and symlink only the
	# git-tracked config files back into dotfiles.
	if [[ -L "${HOME}/.apm" ]]; then
		unlink "${HOME}/.apm"
	fi
	mkdir -p "${HOME}/.apm"
	for apm_file in .gitignore apm.yml config.json marketplaces.json; do
		if [[ -e "${SCRIPT_DIR}/apm/${apm_file}" ]]; then
			ln -fsvn "${SCRIPT_DIR}/apm/${apm_file}" "${HOME}/.apm/${apm_file}"
		fi
	done
	# apm rewrites apm.lock.yaml in place, replacing a symlink with a regular
	# file, so copy it in and back out instead of linking it.
	if [[ -f "${SCRIPT_DIR}/apm/apm.lock.yaml" ]]; then
		cp "${SCRIPT_DIR}/apm/apm.lock.yaml" "${HOME}/.apm/apm.lock.yaml"
	fi
	(cd "${HOME}/.apm" && apm install -g)
	if [[ -f "${HOME}/.apm/apm.lock.yaml" ]]; then
		cp "${HOME}/.apm/apm.lock.yaml" "${SCRIPT_DIR}/apm/apm.lock.yaml"
		chmod 644 "${SCRIPT_DIR}/apm/apm.lock.yaml"
	fi
}

setup_agent() {
	local agent_name=$1
	local mode=$2
	local command_name
	local config_path
	local agents_filename
	local main_settings_filename
	local skills_path
	local rules_path
	{
		read -r command_name
		read -r config_path
		read -r agents_filename
		read -r main_settings_filename
		read -r skills_path
		read -r rules_path
	} < <(get_agent_config "${agent_name}" || true)

	if [[ -z "${config_path}" ]]; then
		printf "\033[1;31m✗ Unknown agent: %s\033[0m\n" "${agent_name}"
		printf "\033[1;33mAvailable agents: %s\033[0m\n" "${SUPPORTED_AGENTS[*]}"
		return 1
	fi

	case "${mode}" in
	link)
		link_agent_config "${agent_name}" "${command_name}" "${config_path}" "${agents_filename}" "${main_settings_filename}" "${skills_path}" "${rules_path}"
		;;
	install)
		install_agent_apm "${agent_name}"
		;;
	*)
		link_agent_config "${agent_name}" "${command_name}" "${config_path}" "${agents_filename}" "${main_settings_filename}" "${skills_path}" "${rules_path}"
		install_agent_apm "${agent_name}"
		;;
	esac
}

# detect_installed_agents
# Fills INSTALLED_AGENTS with every supported agent whose Homebrew cask is
# installed, printing a line for each agent.
detect_installed_agents() {
	local agent config cask
	INSTALLED_AGENTS=()
	printf "\n\033[1;36m=== Detecting installed agents via Homebrew ===\033[0m\n"
	if ! command -v brew >/dev/null 2>&1; then
		printf "\033[1;31m✗ brew not found, so installed agents cannot be detected. Specify one with -a <agent> (%s)\033[0m\n" "${SUPPORTED_AGENTS[*]}"
		return 1
	fi
	for agent in "${SUPPORTED_AGENTS[@]}"; do
		# The cask is the last line of the agent's config.
		config=$(get_agent_config "${agent}")
		cask=${config##*$'\n'}
		if brew list --cask "${cask}" >/dev/null 2>&1; then
			printf "\033[1;32m✓ Detected %s (cask %s)\033[0m\n" "${agent}" "${cask}"
			INSTALLED_AGENTS+=("${agent}")
		else
			printf "\033[1;33m- Skipped %s: cask %s not installed\033[0m\n" "${agent}" "${cask}"
		fi
	done
}

AGENT=""
MODE="all"

while [[ $# -gt 0 ]]; do
	case "$1" in
	--help | -h)
		show_agent_usage
		exit 0
		;;
	--agent | -a)
		if [[ -z "$2" || "$2" == -* ]]; then
			echo "Error: --agent requires an argument"
			show_agent_usage
			exit 1
		fi
		AGENT="$2"
		shift 2
		;;
	--link-files-only | -l)
		MODE="link"
		shift
		;;
	--install-apm-only | -i)
		MODE="install"
		shift
		;;
	*)
		echo "Unknown option: $1"
		show_agent_usage
		exit 1
		;;
	esac
done

if [[ -n "${AGENT}" ]]; then
	setup_agent "${AGENT}" "${MODE}"
	exit
fi

# apm install -g deploys to every target in genai/apm/apm.yml whichever agent
# is named, so -i alone runs it once without asking Homebrew.
if [[ "${MODE}" = "install" ]]; then
	install_agent_apm "all agents"
	exit
fi

detect_installed_agents || exit 1
if ((${#INSTALLED_AGENTS[@]} == 0)); then
	printf "\033[1;33m⚠ No supported agent is installed via Homebrew. Nothing to set up\033[0m\n"
	exit 0
fi
status=0
for agent in "${INSTALLED_AGENTS[@]}"; do
	setup_agent "${agent}" link || status=1
done
if [[ "${MODE}" = "all" ]]; then
	install_agent_apm "${INSTALLED_AGENTS[*]}" || status=1
fi
exit "${status}"
