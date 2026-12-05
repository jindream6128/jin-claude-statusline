---
name: uninstall
description: Remove the jin-claude-statusline status line and restore the status line that was there before.
disable-model-invocation: true
allowed-tools: AskUserQuestion
---

# Uninstall the status line

Talk to the user in their language.

1. Confirm first with AskUserQuestion (single-select): "Remove jin-claude-statusline?" — Remove · Cancel.
   Stop if the user cancels.
2. Run one command:
   - Windows: `powershell -NoProfile -ExecutionPolicy Bypass -File "${CLAUDE_PLUGIN_ROOT}/scripts/install.ps1" -Uninstall`
   - macOS / Linux: `pwsh -NoProfile -File "${CLAUDE_PLUGIN_ROOT}/scripts/install.ps1" -Uninstall`

   What it does: if `statusLine` in `~/.claude/settings.json` points to this status line, it backs up `settings.json`,
   then restores the status line used before installation (or removes `statusLine` if there was none).
   It deletes `~/.claude/jin-claude-statusline.json` and `~/.claude/jin-claude-statusline/`. Backups are kept.
3. Report the result. To remove the plugin itself as well, the user runs
   `/plugin uninstall jin-claude-statusline@jin-claude-statusline`.
