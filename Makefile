.PHONY: all init xcode link defaults brew editor genai runtime tracker

# Set up everything (the default goal). runtime comes before genai because
# its mise install provides apm, which genai/setup.sh uses for skills.
all: init runtime genai editor tracker

# Initialize macOS without any app sign-in.
init: xcode link defaults brew

# Set Xcode preference.
xcode:
	@printf "\n\033[1;34m========================================\033[0m\n"
	@printf "\033[1;34m  Run xcode.sh\033[0m\n"
	@printf "\033[1;34m========================================\033[0m\n"
	@common/xcode.sh

# Link common dotfiles.
link:
	@printf "\n\033[1;34m========================================\033[0m\n"
	@printf "\033[1;34m  Run link.sh\033[0m\n"
	@printf "\033[1;34m========================================\033[0m\n"
	@common/link.sh

# Set macOS system preferences.
defaults:
	@printf "\n\033[1;34m========================================\033[0m\n"
	@printf "\033[1;34m  Run defaults.sh\033[0m\n"
	@printf "\033[1;34m========================================\033[0m\n"
	@common/defaults.sh

# Install macOS applications.
brew:
	@printf "\n\033[1;34m========================================\033[0m\n"
	@printf "\033[1;34m  Run brew.sh\033[0m\n"
	@printf "\033[1;34m========================================\033[0m\n"
	@common/brew.sh

# Setup editor settings for every editor whose Homebrew cask is installed.
editor:
	@printf "\n\033[1;34m========================================\033[0m\n"
	@printf "\033[1;34m  Run editor/setup.sh\033[0m\n"
	@printf "\033[1;34m========================================\033[0m\n"
	@editor/setup.sh

# Setup GenAI agent settings for every agent whose Homebrew cask is installed.
genai:
	@printf "\n\033[1;34m========================================\033[0m\n"
	@printf "\033[1;34m  Run genai/setup.sh\033[0m\n"
	@printf "\033[1;34m========================================\033[0m\n"
	@genai/setup.sh

# Setup runtime environment for every runtime whose Homebrew formula is installed.
runtime:
	@printf "\n\033[1;34m========================================\033[0m\n"
	@printf "\033[1;34m  Run runtime/setup.sh\033[0m\n"
	@printf "\033[1;34m========================================\033[0m\n"
	@runtime/setup.sh

# Setup tracker config for every tracker whose Homebrew cask is installed.
tracker:
	@printf "\n\033[1;34m========================================\033[0m\n"
	@printf "\033[1;34m  Run tracker/setup.sh\033[0m\n"
	@printf "\033[1;34m========================================\033[0m\n"
	@tracker/setup.sh
