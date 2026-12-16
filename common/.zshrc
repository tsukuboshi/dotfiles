# Set aws tmp profile
export SSO_PROFILE="$(getconf DARWIN_USER_TEMP_DIR)sso_profile"

# Set the prompt
_colorize_prompt() {
  local color=$1
  local text=$2
  echo "%F{${color}}%B${text}%b%f"
}

_parse_username() {
  _colorize_prompt "1" "%n"  # red
}

_parse_current_dir() {
  _colorize_prompt "2" "%1~"  # green
}

_parse_git_branch() {
  local branch=$(git branch --show-current 2>/dev/null)
  if [ -n "$branch" ]; then
    _colorize_prompt "4" "${branch}"  # blue
  fi
}

_parse_aws_profile() {
  local profile=""
  if [ -n "$AWS_VAULT" ]; then
    profile="$AWS_VAULT"
  elif [ -n "$AWS_PROFILE_DISPLAY" ]; then
    profile="$AWS_PROFILE_DISPLAY"
  elif [ -n "$AWS_PROFILE" ]; then
    profile="$AWS_PROFILE"
  elif [ -f $SSO_PROFILE ]; then
    # Ignore if older than 1 hour (3600 seconds)
    local file_age=$(( $(date +%s) - $(stat -f %m $SSO_PROFILE 2>/dev/null || echo 0) ))
    if [ "$file_age" -lt 3600 ]; then
      profile=$(grep '^export AWS_PROFILE_DISPLAY=' $SSO_PROFILE 2>/dev/null | sed 's/^export AWS_PROFILE_DISPLAY=//')
    fi
  fi

  if [ -n "$profile" ]; then
    _colorize_prompt "208" "${profile}"  # orange
  fi
}

_parse_git_status() {
  local git_status
  git_status=$(git status --porcelain 2>/dev/null)
  local git_exit_code=$?

  # Not a git repository
  if [ $git_exit_code -ne 0 ]; then
    _colorize_prompt "0" "%#"  # black
    return
  fi

  local status_symbols=""

  # Untracked files (?? at start)
  if echo "$git_status" | grep -q '^??'; then
    status_symbols="${status_symbols}$(_colorize_prompt "46" "?")"  # bright green
  fi

  # Modified files (M in second column)
  if echo "$git_status" | grep -q '^.M'; then
    status_symbols="${status_symbols}$(_colorize_prompt "3" "!")"  # yellow
  fi

  # Deleted files (D in second column)
  if echo "$git_status" | grep -q '^.D'; then
    status_symbols="${status_symbols}$(_colorize_prompt "5" "✖")"  # magenta
  fi

  # Staged files (M, A, D, R, C in first column)
  if echo "$git_status" | grep -q '^[MADRC]'; then
    status_symbols="${status_symbols}$(_colorize_prompt "6" "●")"  # cyan
  fi

  # Unpushed commits (ahead of upstream)
  local unpushed
  unpushed=$(git rev-list @{upstream}..HEAD --count 2>/dev/null)
  if [ -n "$unpushed" ] && [ "$unpushed" -gt 0 ]; then
    status_symbols="${status_symbols}$(_colorize_prompt "135" "↑")"  # purple
  fi

  # Fully synced
  if [ -z "$status_symbols" ]; then
    status_symbols="$(_colorize_prompt "7" "✓")"  # white
  fi

  echo "${status_symbols}"
}

setopt PROMPT_SUBST

_build_prompt() {
  local result=""
  for func in "$@"; do
    local output=$($func)
    [ -n "$output" ] && result+="${result:+ }${output}"
  done
  echo "\n$result "
}

PROMPT_PARTS=(_parse_username _parse_current_dir _parse_git_branch _parse_aws_profile _parse_git_status)
PROMPT='$(_build_prompt "${PROMPT_PARTS[@]}")'

# Set the language
export LANG="ja_JP.UTF-8"

# Set git
export PATH="/opt/homebrew/bin:$PATH"

# Set ~/.local/bin (uv tools, kiro-cli)
export PATH="$PATH:$HOME/.local/bin"

# Set brew
if ! command -v brew &>/dev/null; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
fi

# Set rancher desktop
if ! command -v rdctl &>/dev/null; then
  export PATH="$HOME/.rd/bin:$PATH"
fi

# Set vscode
if ! command -v code &>/dev/null; then
  export PATH="/Applications/Visual Studio Code.app/Contents/Resources/app/bin:$PATH"
fi

# Set mise
if command -v mise &>/dev/null; then
  eval "$(mise activate zsh)"
fi

# Set Typescript Compiler
if ! command -v tsc &>/dev/null && command -v npm &>/dev/null; then
  export PATH="$(npm prefix -g):$PATH"
fi

# Set zsh-completions
if type brew &>/dev/null; then
  FPATH=$(brew --prefix)/share/zsh-completions:$FPATH

  autoload -Uz compinit
  compinit

  autoload -Uz +X bashcompinit
  bashcompinit
fi

# Set aws-completion
if command -v aws_completer &>/dev/null; then
  complete -C aws_completer aws
fi

# Set 1Password CLI plugins
if command -v op &>/dev/null && [ -f "$HOME/.config/op/plugins.sh" ]; then
  source "$HOME/.config/op/plugins.sh"
fi

# Set the models Claude Code maps its opus and sonnet aliases to, kept out of genai/settings.json because its env would override these
# Override them in ~/.zshrc.local; claude-ent in .zlogin swaps in the CLAUDE_ENT_* models for the Enterprise plan, which restricts Fable
export ANTHROPIC_DEFAULT_OPUS_MODEL="claude-fable-5-2"
export ANTHROPIC_DEFAULT_SONNET_MODEL="claude-opus-5-5"
CLAUDE_ENT_OPUS_MODEL="claude-opus-5-5"
CLAUDE_ENT_SONNET_MODEL="claude-opus-5-5"

#Auto-Complete function for AWSume
fpath=(~/.awsume/zsh-autocomplete/ $fpath)

# Show aliases by category
function aliases() {
  local ZLOGIN_FILE="${HOME}/.zlogin"
  [ ! -f "${ZLOGIN_FILE}" ] && echo "Error: ${ZLOGIN_FILE} not found" && return 1

  _list_categories() { grep "^# [A-Z]" "${ZLOGIN_FILE}" | grep -v "^# ====" | sed 's/^# /  - /'; }

  if [[ "$1" =~ ^(-h|--help|help)$ ]]; then
    echo "\nAvailable categories:"; _list_categories
    echo "\nUsage: aliases [keyword] ...\nExample: aliases (show all) | aliases system git"
    return 0
  fi

  # Get categories to show
  local -a categories_to_show
  if [ $# -eq 0 ]; then
    while IFS= read -r line; do
      [[ "$line" =~ ^#\ [A-Z] ]] && [[ ! "$line" =~ ^#\ ====.*====$ ]] && categories_to_show+=("${line#\# }")
    done < "${ZLOGIN_FILE}"
  else
    categories_to_show=("$@")
  fi

  # Show each category
  local exact_match=$([ $# -eq 0 ] && echo 1 || echo 0)
  for category in "${categories_to_show[@]}"; do
    local in_category=0 found=0
    while IFS= read -r line; do
      [[ "$line" =~ ^#\ ====.*====$ ]] && continue

      if [[ "$line" =~ ^#\ [A-Z] ]]; then
        [ $in_category -eq 1 ] && break
        local cat_name="${line#\# }"
        if ([ $exact_match -eq 1 ] && [[ "${cat_name}" == "${category}" ]]) || ([ $exact_match -eq 0 ] && echo "${cat_name}" | grep -qi "${category}"); then
          found=1
          in_category=1
          echo "\n\033[1;34m=== ${cat_name} ===\033[0m"
        fi
      elif [ $in_category -eq 1 ] && [ -n "$line" ]; then
        echo "$line"
      fi
    done < "${ZLOGIN_FILE}"

    [ $found -eq 0 ] && [ $# -gt 0 ] && echo "\nCategory not found: ${category}"
  done

  # Show help if nothing found
  if [ $# -gt 0 ]; then
    for cat in "$@"; do
      _list_categories | grep -qi "${cat}" && echo "" && return 0
    done
    echo "\nAvailable categories:"
    _list_categories
  fi
  echo ""
}

# Load machine-local settings kept out of git (e.g. CLAUDE_ENT_TOKEN_REF)
[ -f "$HOME/.zshrc.local" ] && source "$HOME/.zshrc.local"

### MANAGED BY RANCHER DESKTOP START (DO NOT EDIT)
export PATH="$HOME/.rd/bin:$PATH"
### MANAGED BY RANCHER DESKTOP END (DO NOT EDIT)
