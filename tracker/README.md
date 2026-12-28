## Required

- [ActivityWatch \- Open\-source time tracker](https://activitywatch.net/)

## Setup every installed tracker

Without `-t`, the script checks Homebrew and sets up every supported tracker whose cask is installed (`activitywatch`).

```bash
./tracker/setup.sh
```

## Setup ActivityWatch

1. Execute tracker setup script with the tracker option set to activitywatch.

```bash
./tracker/setup.sh -t activitywatch
```

The script links `aw-qt.toml`, `aw-server.toml`, `aw-watcher-window.toml` and `aw-watcher-afk.toml` into `~/Library/Application Support/activitywatch/<module>/`.
ActivityWatch reads them when its modules start, so restart ActivityWatch after changing them ([Configuration](https://docs.activitywatch.net/en/latest/configuration.html)).
