# Android Logcat Plugin for Phasm

A zero-dependency example WebView plugin that streams live `adb logcat` output inside a Phasm tab with level/regex filtering, clickable stacktrace links (`FileName.kt:42`), and one-click **Send to Agent** pasting into the active terminal.

## Install

Copy or symlink this folder into Phasm's global plugins directory (or `<workspace>/.phasm/plugins/android-logcat/` for a single project):

```sh
mkdir -p ~/.config/phasm/plugins
ln -s "$(pwd)/examples/plugins/android-logcat" ~/.config/phasm/plugins/android-logcat
```

Then open the **Command Palette** (`⇧⌘P`) in Phasm and run **Android Logcat**.

> Requires `adb` (Android SDK Platform-Tools) on your `PATH`.

## Development

Prebuilt assets live in `dist/` so the plugin works immediately without `npm install`.

To rebuild `dist/main.js` after editing `src/main.ts` (if you have TypeScript installed):

```sh
tsc -p tsconfig.json
```

Press `⌘R` inside the plugin tab to reload, or inspect the view in **Safari → Develop → Phasm**.
