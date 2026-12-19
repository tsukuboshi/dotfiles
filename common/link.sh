#!/bin/bash

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

printf "\n\033[1;36m=== Creating symbolic links ===\033[0m\n"
status=0
for dotfile in "${SCRIPT_DIR}"/.??*; do
	[[ "${dotfile}" == "${SCRIPT_DIR}/.git" ]] && continue
	[[ "${dotfile}" == "${SCRIPT_DIR}/.github" ]] && continue
	[[ "${dotfile}" == "${SCRIPT_DIR}/.DS_Store" ]] && continue
	# Samples such as .zshrc.local.example are copied by hand, not linked
	[[ "${dotfile}" == *.example ]] && continue

	ln -fnsv "${dotfile}" "${HOME}" || status=1
done
exit "${status}"
