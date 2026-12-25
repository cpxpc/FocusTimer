# Focus Timer

A quiet focus timer for macOS that lives in your menu bar.

![The Today page in light and dark mode](docs/today.png)

- **Schedules, not just timers.** Say when you work (cron expressions) and how long to focus and rest. The rounds follow the clock.
- **Task sessions.** Pick up to three small tasks, each with its own time. When time is up it asks, and what comes up meanwhile is parked for later.
- **From any app.** ⌃⌥N opens one line to park a small task, or do it now. ⌃⌥Return marks the current task done. Both can be changed in Settings.
- **Breaks you take.** A full-screen break with no skip button, with 30 seconds' notice. Pausing just before one doesn't avoid it, and during a task session it waits for the current task to end. Turn it off in Settings.
- **Menu bar status.** A ring that empties as the round goes by, with the minutes left beside it.
- **Borrow time.** Take a longer break now and pay it back later at 1.5×.
- **Insights.** Focused time against the plan, the hours you focus best, and how long tasks really take. Finished tasks earn points towards five levels, which never go down.
- **Your data stays on your Mac.** It is a JSON file, with import and export.

## Install

Download the zip from [Releases](https://github.com/cpxpc/FocusTimer/releases/latest), unzip it and move **Focus Timer** to Applications. It runs on Apple silicon and Intel Macs with macOS 14 or later.

The app is not notarized by Apple, so macOS blocks it the first time. Open it once, then go to System Settings → Privacy & Security and click **Open Anyway**. Or build it yourself:

## Build

Needs macOS 14 or later and Xcode with Swift 6.

```sh
./build.sh
open "build/Focus Timer.app"
```

## Develop

```sh
swift test
```

| Path | What it holds |
|---|---|
| `Sources/FocusCore` | Schedules, rounds, borrowing, task sessions, breaks, levels and statistics. No UI. |
| `Sources/FocusTimer` | The menu bar item, window and views. |
| `Tests/FocusCoreTests` | Engine and task tests, and parity tests against the original web page. |
| `Focus timer.html` | The web page this app grew from. The parity tests run its code, so keep it here. |

Data is stored in `~/Library/Application Support/FocusTimer/data.json`. Tasks are also copied to `tasks.json`, because version 1.0 drops them from the main file. Set `FOCUS_TIMER_HOME` to use another folder while testing.

## License

[MIT](LICENSE)
