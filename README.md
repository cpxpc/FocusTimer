# Focus Timer

A quiet focus timer for macOS that lives in your menu bar.

![The Today page in light and dark mode](docs/today.png)

- **Schedules, not just timers.** Say when you work (cron expressions) and how long to focus and rest. The rounds follow the clock.
- **Menu bar status.** A ring that empties as the round goes by, with the minutes left beside it.
- **Borrow time.** Take a longer break now and pay it back later at 1.5×.
- **Insights.** Focused time against the plan, and the hours you focus best.
- **Your data stays on your Mac.** It is one JSON file, with import and export.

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
| `Sources/FocusCore` | Schedules, rounds, borrowing and statistics. No UI. |
| `Sources/FocusTimer` | The menu bar item, window and views. |
| `Tests/FocusCoreTests` | Engine tests, and parity tests against the original web page. |
| `Focus timer.html` | The web page this app grew from. The parity tests run its code, so keep it here. |

Data is stored in `~/Library/Application Support/FocusTimer/data.json`. Set `FOCUS_TIMER_HOME` to use another folder while testing.

## License

[MIT](LICENSE)
