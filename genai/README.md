# GenAI

## Required

- [Claude Code \- Anthropic](https://docs.anthropic.com/en/docs/claude-code)
- [Codex CLI \- OpenAI](https://developers.openai.com/codex/cli) (optional, only when using `-a codex`)
- [Antigravity CLI \- Google](https://antigravity.google/) (optional, only when using `-a agy`)
- [apm \- Agent Package Manager](https://microsoft.github.io/apm/) (installed via `mise install`)

## Setup every installed agent

Without `-a`, the script checks Homebrew and sets up every supported agent whose cask is installed (`claude-code`, `codex`, `kiro-cli`, `antigravity-cli`).
apm-managed skills are installed once, since `apm install -g` deploys to every target listed in `apm/apm.yml`.

```bash
./genai/setup.sh
```

## Setup Claude Code

```bash
./genai/setup.sh -a claude
```

## Setup Codex CLI

```bash
./genai/setup.sh -a codex
```

## Setup Kiro CLI

```bash
./genai/setup.sh -a kiro
```

## Setup Antigravity CLI

```bash
./genai/setup.sh -a agy
```
