---
name: update
description: Install the new version of the jin-claude-statusline renderer after a plugin update. Keeps the mode, hidden items and theme; asks nothing.
disable-model-invocation: true
allowed-tools: Read
---

# Update the status line

Talk to the user in their language.

The status line runs a copy of the renderer in `~/.claude/jin-claude-statusline/`, not the plugin folder.
Updating the plugin alone does not change that copy; this command copies the new version there.

1. Run one command. Do not ask anything first:
   - Windows: `powershell -NoProfile -ExecutionPolicy Bypass -File "${CLAUDE_PLUGIN_ROOT}/scripts/install.ps1" -Update`
   - macOS / Linux: `pwsh -NoProfile -File "${CLAUDE_PLUGIN_ROOT}/scripts/install.ps1" -Update`

   What it does: it checks that `statusLine` in `~/.claude/settings.json` points to this status line,
   test-runs the new renderer in a temporary folder, then copies it to `~/.claude/jin-claude-statusline/`.
   It does not touch the personal settings (`~/.claude/jin-claude-statusline.json`).
   It backs up and changes `settings.json` only if the `statusLine` entry itself needs to change.

2. Report the result:
   - Exit code 0 with `Version: <old> -> <new>`: tell the user it was updated to `<new>`, that the mode, theme and
     hidden items were kept, and that it appears on the next refresh (no restart needed).
   - Exit code 0 with `Already up to date`: the plugin folder has the same version as the installed copy
     (the files were copied again anyway). If the user expected a new version, tell them to update the plugin first,
     then reload, then run this command again:
     1. Update the plugin from the `/plugin` menu
        (or in a terminal: `claude plugin marketplace update jin-claude-statusline` and
        `claude plugin update jin-claude-statusline@jin-claude-statusline`)
     2. `/reload-plugins` (or restart Claude Code)
     3. `/jin-claude-statusline:update`
   - `ERROR: ... is not installed`: suggest `/jin-claude-statusline:setup` instead.
   - Any other `ERROR:` line: show it. When the test run fails, the installed status line and `settings.json`
     are left unchanged, so nothing needs to be undone.
