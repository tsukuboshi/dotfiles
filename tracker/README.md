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

## Analyze the recorded time

In Claude Code, `/analyze-activity [YYYYMMDD [YYYYMMDD]]` analyzes the recorded time of a period with the global skill `genai/skills/analyze-activity/`: the 7 days ending today, the 7 days ending the date given, or the days between the two dates given.
It sets the period against the one before it, reports focus blocks, app switches, active time per hour, time outside working hours (weekdays 9:00 to 18:00) and uncategorized time, and proposes experiments for the next period. The top apps and titles are left to the ActivityWatch UI.
Its `fetch_activity.sh` reaches ActivityWatch on localhost, so `genai/settings.json` runs that one command outside the sandbox through `sandbox.excludedCommands` and denies sandboxed writes to its directory.
