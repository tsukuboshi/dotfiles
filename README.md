# dotfiles

## Overview

This repository contains scripts to set macOS.

## Required

- [macOS](https://www.apple.com/jp/macos/)

## Install

1. Download installation materials.

```shell
git clone https://github.com/tsukuboshi/dotfiles
```

1. Move to target repository.

```shell
cd dotfiles
```

1. Build macOS from Makefile.

```shell
make
```

`make` (same as `make all`) runs every setup: it runs `make init`, then sets up mise runtimes (`runtime`), the GenAI agents with apm skills (`genai`: Claude Code, Codex CLI, Kiro CLI and Antigravity CLI), editor settings and extensions (`editor`: VS Code and Cursor), and activity tracker config (`tracker`: ActivityWatch), each for the supported runtimes whose Homebrew formula is installed or the supported apps whose Homebrew cask is installed.
The later steps need apps installed and signed in, so on a fresh Mac run `make init` first, which only sets Xcode, links the common dotfiles, sets macOS defaults and installs Homebrew packages (`xcode`, `link`, `defaults`, `brew`).

```shell
make init
```

1. Additional setup required (for the parts `make init` leaves out, or a step of `make all` that skipped because its app was not ready, such as the `code` command for VS Code):

- Editor: Follow instructions in `editor/README.md`
- GenAI Agent: Follow instructions in `genai/README.md`
- Launcher: Follow instructions in `launcher/README.md`
- Runtime Management: Follow instructions in `runtime/README.md`
- Activity Tracker: Follow instructions in `tracker/README.md`

## Repository Structure

- `common/`: Setup scripts
- `editor/`: Editor configurations
- `genai/`: GenAI Agent configurations
- `launcher/`: Launcher configurations
- `runtime/`: Programming Language Runtime Management configurations
- `tracker/`: Activity Tracker configurations

## References

- [Macの環境をdotfilesでセットアップしてみた改](https://zenn.dev/tsukuboshi/articles/6e82aef942d9af)
- [Macの環境をdotfilesでセットアップしてみた \| DevelopersIO](https://dev.classmethod.jp/articles/joined-mac-dotfiles-customize/)
