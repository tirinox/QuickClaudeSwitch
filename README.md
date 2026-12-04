# QuickClaudeSwitch

A macOS menu-bar launcher for jumping between sessions of the **Claude desktop app** (the Code tab).
Press a hotkey, see your sessions grouped by project with the ones waiting for you on top,
and open the right one in a keystroke or a click.

> Unofficial, personal project. Not affiliated with or endorsed by Anthropic.
> It reads files the Claude app writes; their format is undocumented and may change.

## Features

- **Global hotkey** (F18 by default, plus an optional second one) opens a Spotlight-style panel
  over any app, Space or full-screen window.
- **"Waiting for you" first**: sessions with a question, a permission prompt or a failure,
  across all projects. The window opens with the first of them selected, so hotkey + Return is
  often all it takes.
- **Projects**: your own groups of Claude environments and folders, three most recent sessions each;
  go into a project to see all of its sessions.
- **Search** as you type, across titles, folders, branches and the last turn's summary.
- **Status per session**: waiting, working, failed, unread, sleeping. Optional Claude Code hooks add
  "waiting for permission" and make changes instant.
- **Menu bar icon** shows how many sessions wait for you; its menu lists them.
- **Settings**: projects editor, hotkeys, hooks.

## Keys

| Key | Action |
|---|---|
| ↑ ↓ | Move the selection |
| Return | Open the session / go into the project |
| ⌘1 … ⌘9 | Open the numbered session |
| → or Tab | Go into the selected project (or the selected session's project) |
| ← or Esc | Back to all projects |
| ⌥1 … ⌥9 | Go into project N |
| Esc | Clear the search, then close |
| ⌘, | Settings |

## Requirements

- macOS 14 or later
- The Claude desktop app with Code sessions
- Xcode 16 or later to build

## Build and run

```sh
git clone https://github.com/tirinox/QuickClaudeSwitch.git
cd QuickClaudeSwitch
open QuickClaudeSwitch.xcodeproj   # then Run
```

or from the command line:

```sh
xcodebuild -project QuickClaudeSwitch.xcodeproj -scheme QuickClaudeSwitch -configuration Release -derivedDataPath build build
open build/Build/Products/Release/QuickClaudeSwitch.app
```

The app lives in the menu bar (no Dock icon). It is not sandboxed: it needs to read the Claude app's
files and, if you install the hooks, edit `~/.claude/settings.json`.

Tests: `xcodebuild test -project QuickClaudeSwitch.xcodeproj -scheme QuickClaudeSwitch`

## Projects

Projects are stored in `~/.config/QuickClaudeSwitch/projects.json` and edited in
Settings › Projects (or by hand; the file is re-read every time the window opens).
On first run it is created with one project per Claude environment.

```json
[
  {
    "name": "Acme",
    "environments": ["acme-api", "acme-app"],
    "folders": ["~/Projects/acme"]
  }
]
```

- `environments`: names or ids of the Claude app's environments.
- `folders`: extra folders for sessions started outside an environment; subfolders count too.
- The order of projects is their ⌥ number.

A session belongs to the project of its environment; otherwise to the project with the deepest
folder (its own or one of its environments') that contains the session's folder.

## Live status hooks (optional)

Settings › Statuses › Install adds hooks to `~/.claude/settings.json`, after saving a backup next to it
(`settings.json.qcs-backup-<time>`). Each entry is marked with `# QuickClaudeSwitch`; Remove deletes
only those, and other hooks are left as they were. The hook is a small `sh` script that writes
`<state> <unix time>` to `~/Library/Application Support/QuickClaudeSwitch/hooks/<session id>`.
Hooks apply to sessions started or resumed after installing.

## How it works

| Data | Where |
|---|---|
| Sessions | `~/Library/Application Support/Claude/claude-code-sessions/*/*/local_*.json` |
| Environments | `~/Library/Application Support/Claude/ccd-session-presets.json` |
| Hook states | `~/Library/Application Support/QuickClaudeSwitch/hooks/` |

Files are watched with FSEvents and only changed ones are re-read. A session is opened with its
`claude://claude.ai/epitaxy/<session id>` link.

Everything stays on your Mac: the app makes no network requests and only reads session metadata.

Design notes (in Russian): [DESIGN.md](DESIGN.md).

## License

Not chosen yet.
