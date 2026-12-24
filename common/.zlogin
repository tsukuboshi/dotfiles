# ============================================================================
# System
# ============================================================================

alias ..='cd ..'
alias ...='cd ../..'
alias ....='cd ../../..'

alias ll='ls -lF'
alias la='ls -lAF'

# rm() {
#   echo "rm is disabled to prevent accidental permanent deletion. Use 'trash' instead. Example: trash $*" >&2
#   return 1
# }

alias delds='find . -name ".DS_Store" -type f -ls -delete'

function relogin (){
  local SHELL_TYPE=${1:-/bin/zsh}
  exec "${SHELL_TYPE}" -l
}
alias myip='curl inet-ip.info'
alias mysh='echo $0'

alias sudo='sudo '

function otp (){
  local ITEMID=${1:-AWS}
  op item get ${ITEMID} --otp
}

# ============================================================================
# Brew
# ============================================================================

_pkg_header() { print -P "\n%F{$1}%B=== $2 ===%b%f" }

_with_sudo() {
  read -rs "?Password: " _pw; echo
  local askpass="$(mktemp)"
  trap 'rm -f "$askpass"; unset _pw' EXIT INT TERM
  printf '#!/bin/sh\necho "%s"\n' "$_pw" > "$askpass"
  chmod 700 "$askpass"
  SUDO_ASKPASS="$askpass" "$@"
  rm -f "$askpass"
  unset _pw
  trap - EXIT INT TERM
}

_brew_list()     { _pkg_header cyan "Homebrew Formulae List"; brew list --formula }
_cask_list()     { _pkg_header cyan "Homebrew Casks List"; brew list --cask }
_mas_list()      { _pkg_header cyan "App Store Apps List"; mas list }

_brew_outdated() { _pkg_header yellow "Homebrew Formulae Outdated"; brew upgrade --dry-run }
_cask_outdated() { _pkg_header yellow "Homebrew Casks Outdated"; brew upgrade --cask --greedy --dry-run }
_mas_outdated()  { _pkg_header yellow "App Store Apps Outdated"; mas outdated }

_brew_upgrade()  { _pkg_header green "Homebrew Formulae Upgrade"; brew upgrade --no-ask }
_cask_upgrade()  { _pkg_header green "Homebrew Casks Upgrade"; _with_sudo brew upgrade --cask --greedy --no-ask }
_mas_upgrade()   { _pkg_header green "App Store Apps Upgrade"; mas upgrade --no-ask }

_brew_cleanup()  { _pkg_header green "Homebrew Cleanup"; brew cleanup }

p() {
  local input="$1"
  local op="${input: -1}"
  local targets="${input:0:${#input}-1}"

  for t in $(echo "$targets" | fold -w1); do
    case "${t}${op}" in
      cl) _cask_list ;;
      co) _cask_outdated ;;
      cu) _cask_upgrade ;;
      bl) _brew_list ;;
      bo) _brew_outdated ;;
      bu) _brew_upgrade ;;
      ml) _mas_list ;;
      mo) _mas_outdated ;;
      mu) _mas_upgrade ;;
      *) echo "Unknown: ${t}${op}" ;;
    esac
  done

  if [[ "$op" == "u" ]]; then
    _brew_cleanup
  fi
}

alias bbl='brew bundle list --global --all'
alias bbc='brew bundle check --global --formula'
alias bbi='brew bundle install --global'

# ============================================================================
# Git
# ============================================================================

alias gb='git branch --all'
alias gbl='git branch'
alias gbr='git branch --remote'
function gbd (){
  local LOCAL_BRANCH=$1
  git branch -D "${LOCAL_BRANCH}"
}
alias gst='git status'
alias gfe='git fetch origin'
alias gfea='git fetch --all'
alias gme='git merge origin'
function gpl (){
  local CURRENT_BRANCH=${1:-$(git branch --no-color 2> /dev/null | sed -e '/^[^*]/d' -e 's/* \(.*\)/\1/')}
  git pull origin "${CURRENT_BRANCH}"
}
alias gpla='git pull --all'
function gsw (){
  local BRANCH=${1:--}
  git switch "${BRANCH}"
}
function gswc (){
  local CURRENT_BRANCH="${1:-$(git branch --no-color 2> /dev/null | sed -e '/^[^*]/d' -e 's/* \(.*\)/\1/')_$(date +%Y%m%d)}"
  git switch -c "${CURRENT_BRANCH}"
}
function grb (){
  local FROM_BRANCH=${1:-main}
  git rebase -i origin/${FROM_BRANCH}
}
function gcpcm (){
  local FROM_BRANCH=${1:-main}
  local TO_BRANCH=${2:-$(git branch --no-color 2> /dev/null | sed -e '/^[^*]/d' -e 's/* \(.*\)/\1/')}
  echo "Git pull from ${FROM_BRANCH}..."
  git checkout ${FROM_BRANCH}
  git pull origin ${FROM_BRANCH}
  echo "Git merge to ${TO_BRANCH}..."
  git checkout ${TO_BRANCH}
  git merge ${FROM_BRANCH}
}
function guis (){
  local FILE=${1:-CLAUDE.md}
  git update-index --skip-worktree "${FILE}"
}
function guin (){
  local FILE=${1:-CLAUDE.md}
  git update-index --no-skip-worktree "${FILE}"
}
function gad (){
  local FILE=${1:-.}
  git add "${FILE}"
}
alias gax='git reset HEAD'
function grm (){
  local FILE=$1
  git rm "${FILE}"
}
function gcom (){
  local MESSAGE=${1:-fix}
  git commit -m "${MESSAGE}"
}
function gcoma (){
  local MESSAGE=${1:-fix}
  git commit --amend -m "${MESSAGE}"
}
function gch () {
  local FILE_NAME=${1:-.}
  git checkout "${FILE_NAME}"
}
function gcl () {
  local FILE_NAME=${1:-.}
  git clean -df "${FILE_NAME}"
}
function grs (){
  local FILE_NAME=${1:-.}
  git reset HEAD "${FILE_NAME}"
}
alias gps='git push origin HEAD'
alias gpsf='git push --force-with-lease --force-if-includes origin HEAD'
function gss (){
  local MESSAGE=$1
  git stash save "${MESSAGE}"
}
alias gsu='git stash save -u'
alias gsl='git stash list'
alias gsc='git stash clear'
function gop (){
  local WEB_URL=$(git remote get-url origin)
  WEB_URL="${WEB_URL%.git}"
  WEB_URL="${WEB_URL/git@github.com:/https://github.com/}"
  local BRANCH=$(git branch --show-current)
  open "${WEB_URL}/tree/${BRANCH}"
}

# ============================================================================
# GitHub
# ============================================================================

alias ghc='gh repo create $(basename $(pwd)) --private --push --source .'
alias ghv='gh repo view'
alias ghvw='gh repo view --web'
alias ghpv='gh pr view'
alias ghpvw='gh pr view --web'
alias ghpl='gh pr list --search "involves:@me"'
alias ghplw='gh pr list --search "involves:@me" --web'
alias ghrv='gh run view $(gh run list --branch $(git branch --show-current) --limit 1 --json databaseId --jq ".[0].databaseId")'
alias ghrvw='gh run view $(gh run list --branch $(git branch --show-current) --limit 1 --json databaseId --jq ".[0].databaseId") --web'
function ghch (){
  local PR_NUMBER=$1
  gh pr checkout "${PR_NUMBER}"
}

# ============================================================================
# Mise
# ============================================================================

alias mil='mise list'
alias miu='mise upgrade'

# ============================================================================
# AWS
# ============================================================================

function aps (){
  local PROFILE=${1:-tsukuboshi}
  export AWS_PROFILE=${PROFILE}
}
alias apu='unset AWS_PROFILE'

# function aup() {
#   local PROFILE="tsukuboshi"
#   local USE_MFA=false
#   while getopts "p:m" opt; do
#     case $opt in
#       p) PROFILE="$OPTARG" ;;
#       m) USE_MFA=true ;;
#     esac
#   done
#   shift $((OPTIND - 1))
#   if $USE_MFA; then
#     source awsume ${PROFILE} --mfa-token `otp`
#   else
#     source awsume ${PROFILE}
#   fi
#   exec /bin/zsh -l
# }

function ave() {
  local PROFILE="${AWS_PROFILE}"
  while getopts "p:" opt; do
    case $opt in
      p) PROFILE="$OPTARG" ;;
    esac
  done
  shift $((OPTIND - 1))

  local cmd=$1
  shift 2>/dev/null
  if [[ -n "${aliases[$cmd]}" ]]; then
    aws-vault exec ${PROFILE} -- ${=aliases[$cmd]} "$@"
  else
    aws-vault exec ${PROFILE} -- $cmd "$@"
  fi
}

alias asg='aws sts get-caller-identity'
function asl (){
  local PROFILE=$1
  aws sso login --profile ${PROFILE}
}
function ec2exec (){
  local INSTANCE_ID=$1
  aws ssm start-session --target ${INSTANCE_ID}
}
function ecsexec (){
  local CLUSTER_NAME=$1
  local TASK_ID=$2
  local CONTAINER_NAME=$3
  aws ecs execute-command --cluster ${CLUSTER_NAME} --task ${TASK_ID} --container ${CONTAINER_NAME} --interactive --command "/bin/sh"
}


# ============================================================================
# Terraform
# ============================================================================

alias tin='terraform init'
alias tf='terraform fmt -recursive'
alias tv='terraform validate'
alias tp='terraform plan'
alias ta='terraform apply'
alias ts='terraform state'
alias td='terraform destroy'

function tdoc (){
  local MODULE_PATH=${1:-.}
  terraform-docs markdown table --output-file README.md --output-mode inject ${MODULE_PATH}
}

# ============================================================================
# Docker
# ============================================================================

function dib (){
  local IMAGE=${1:-itest}
  docker image build --platform linux/x86_64 -t ${IMAGE} .
}
alias dil='docker image ls -a'
alias dip='docker image prune'
function dcr (){
  local PORT=${1:-80}
  local IMAGE=${2:-itest}
  local CONTAINER=${3:-ctest}
  docker container run --platform linux/x86_64 --name ${CONTAINER} -d -p ${PORT}:80 ${IMAGE}
}
function dce (){
  local CONTAINER=${1:-ctest}
  docker container exec -it ${CONTAINER} bash
}
function dcs () {
  local CONTAINER=${1:-ctest}
  docker container stop $(docker container ls -a --filter="name=${CONTAINER}" --format="{{.ID}}")
}
function dcrm () {
  local CONTAINER=${1:-ctest}
  docker container rm $(docker container ls -a --filter="name=${CONTAINER}" --format="{{.ID}}")
}
alias dcl='docker container ls -a'
alias dcp='docker container prune'
alias dbp='docker builder prune'
alias dsd='docker system df'
alias dsp='docker system prune'
alias dcu='docker compose up -d'
alias dcd='docker compose down'

# ============================================================================
# Claude
# ============================================================================

alias cus='open https://claude.ai/new#settings/usage'
# Run the claude executable, bypassing the claude function below, with the machine-local settings in genai/settings.local.json, which stays out of git, when it exists
# The project's .claude/settings.local.json is linked to the same file first, since Claude Code reads its sandbox keys from there but not from --settings
function claude-exec (){
  local LOCAL_SETTINGS="${HOME}/dotfiles/genai/settings.local.json"
  bash "${HOME}/dotfiles/genai/link-local-settings.sh" "${LOCAL_SETTINGS}" "${PWD}"
  if [ -f "${LOCAL_SETTINGS}" ]; then
    command claude --settings "${LOCAL_SETTINGS}" "$@"
  else
    command claude "$@"
  fi
}
# Start Claude Code on the /login account
function claude-team (){
  claude-exec "$@"
}
# Start Claude Code on the Enterprise account with a `claude setup-token` token kept in 1Password, mapping opus and sonnet to CLAUDE_ENT_OPUS_MODEL and CLAUDE_ENT_SONNET_MODEL set in .zshrc
# Set CLAUDE_ENT_TOKEN_REF (op://<vault>/<item>/<field>) in ~/.zshrc.local, which stays out of git
function claude-ent (){
  local TOKEN
  if [ -z "${CLAUDE_ENT_TOKEN_REF}" ]; then
    echo "claude-ent: set CLAUDE_ENT_TOKEN_REF in ~/.zshrc.local" >&2
    return 1
  fi
  TOKEN=$(op read "${CLAUDE_ENT_TOKEN_REF}") || return 1
  CLAUDE_CODE_OAUTH_TOKEN=${TOKEN} \
    ANTHROPIC_DEFAULT_OPUS_MODEL=${CLAUDE_ENT_OPUS_MODEL:-${ANTHROPIC_DEFAULT_OPUS_MODEL}} \
    ANTHROPIC_DEFAULT_SONNET_MODEL=${CLAUDE_ENT_SONNET_MODEL:-${ANTHROPIC_DEFAULT_SONNET_MODEL}} \
    claude-exec "$@"
}
# Run claude-ent under the directories listed in CLAUDE_ENT_DIRS, which accepts glob patterns, and claude-team elsewhere
# Set CLAUDE_ENT_DIRS (e.g. CLAUDE_ENT_DIRS=("$HOME/src/github.com/<org>/*")) in ~/.zshrc.local, which stays out of git
function claude (){
  local DIR
  for DIR in "${CLAUDE_ENT_DIRS[@]}"; do
    if [[ "${PWD}/" == ${~DIR}/* ]]; then
      claude-ent "$@"
      return
    fi
  done
  claude-team "$@"
}

# ============================================================================
# Code
# ============================================================================

alias lvsj='ln -fsvn ${HOME}/dotfiles/vscode/settings.json ${HOME}/Library/Application\ Support/Code/User/settings.json'
alias vle='code --list-extensions'
alias lcsj='ln -fsvn ${HOME}/dotfiles/vscode/settings.json ${HOME}/Library/Application\ Support/Cursor/User/settings.json'
alias cle='cursor --list-extensions'
