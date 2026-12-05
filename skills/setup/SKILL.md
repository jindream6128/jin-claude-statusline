---
name: setup
description: Install or reconfigure the jin-claude-statusline status line (display mode, hidden items, theme). After a plugin update, use /jin-claude-statusline:update instead to keep the current settings.
disable-model-invocation: true
allowed-tools: AskUserQuestion, Read
---

# jin-claude-statusline setup

Set up the Catppuccin status line for the Claude Code terminal. Talk to the user in their language.

The work is done by one script, `${CLAUDE_PLUGIN_ROOT}/scripts/install.ps1`. It writes the personal settings
(`~/.claude/jin-claude-statusline.json`), copies the renderer to `~/.claude/jin-claude-statusline/`, test-runs it,
backs up `~/.claude/settings.json` and replaces only its `statusLine` entry. Do not edit `settings.json` yourself.

## 1. Check PowerShell

- Windows: the built-in Windows PowerShell (`powershell`) is used. Nothing to check.
- macOS / Linux: run `pwsh -Version`. If `pwsh` is missing, tell the user to install PowerShell 7
  (macOS: `brew install --cask powershell`) and stop here.

## 2. Ask the display mode

Use AskUserQuestion with one single-select question, "Which display mode?", and these options with previews:

- **Default (Recommended)**: two lines.
  ```
  📁 my-project │ 🌿 main │ 🤖 Opus 5.5 high │ 👤 user@example.com
  🧠 Context ▆▆▆▆▆▆▆▆▆▆ 42% │ ⏳ 5h ▆▆▆▆▆▆▆▆▆▆ 12% │ 📆 7d ▆▆▆▆▆▆▆▆▆▆ 10%
  ```
- **Compact**: one line, no bars.
  ```
  📁 my-project 🌿 main 🤖 Opus │ 🧠 42% │ ⏳ 5h 12% │ 📆 7d 10%
  ```
- **Full**: three lines with tokens, cache, session time, reset times and date.
  ```
  📁 my-project │ 🌿 main │ 🤖 Opus 5.5 high ⚡ │ 👤 user@example.com
  🧠 Context ▆▆▆▆▆▆▆▆▆▆ 42% 84k/200k │ 💾 cache 91% │ 🕒 1h 12m │ 💬 my-session
  ⏳ 5h ▆▆▆▆▆▆▆▆▆▆ 12% ↻ 14:30 │ 📆 7d ▆▆▆▆▆▆▆▆▆▆ 10% ↻ Fri 09:00 │ 📅 12/02 Wed
  ```

## 3. Ask what to hide, then the theme

Ask these in one AskUserQuestion call. The hide questions are multiSelect: everything is shown by default,
and the user only ticks what to hide. Folder, model and context are always shown. Only ask the questions for the chosen mode.

| Mode | Question | Options (item names in brackets) |
| --- | --- | --- |
| Compact | Hide anything? | git branch [branch] · 5h usage [usage5h] · 7d usage [usage7d] |
| Default | Hide from the top line? | git branch [branch] · effort and fast mode [effort,fast] · account email [email] |
| Default | Hide from the bottom line? | 5h usage [usage5h] · 7d usage [usage7d] · context warning "⚠ /compact" [ctxhint] |
| Full | Hide from the top line? | git branch [branch] · effort and fast mode [effort,fast] · account email [email] |
| Full | Hide from the usage lines? | 5h usage [usage5h] · 7d usage [usage7d] · prompt cache [cache] · token count [tokens] |
| Full | Hide from the extras? | session time [duration] · date [date] · session name [session] · context warning [ctxhint] |

Theme question (single-select): **Auto (Recommended)** — follows the Claude Code light/dark theme (Latte / Mocha) ·
**Mocha** (dark) · **Frappé / Macchiato** (dark, softer) · **Latte** (light).
If the user picks Frappé / Macchiato, ask once more which of the two.

## 4. Run the installer

Join all ticked item names with commas; use `none` if nothing was ticked. Run one command
(with the Bash or PowerShell tool; quote the -Hide value as shown):

- Windows:
  `powershell -NoProfile -ExecutionPolicy Bypass -File "${CLAUDE_PLUGIN_ROOT}/scripts/install.ps1" -Mode <compact|default|full> -Hide "<items|none>" -Theme <auto|latte|frappe|macchiato|mocha>`
- macOS / Linux:
  `pwsh -NoProfile -File "${CLAUDE_PLUGIN_ROOT}/scripts/install.ps1" -Mode <...> -Hide "<items|none>" -Theme <...>`

## 5. Report

- Exit code 0: tell the user it is installed, show the paths of the settings backup and personal settings from the output,
  and say the status line appears on the next refresh (no restart needed). Mention `/jin-claude-statusline:mode`,
  `/jin-claude-statusline:theme`, `/jin-claude-statusline:update` (after a plugin update) and `/jin-claude-statusline:uninstall`.
- Any other exit code: show the `ERROR:` line. The script stops before touching `settings.json` when something is wrong,
  so nothing needs to be undone.
