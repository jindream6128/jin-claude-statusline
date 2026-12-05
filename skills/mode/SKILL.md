---
name: mode
description: Switch the jin-claude-statusline display mode (compact / default / full). Hidden items and theme are kept.
argument-hint: "<compact|default|full>"
disable-model-invocation: true
allowed-tools: AskUserQuestion
---

# Switch the status line mode

Talk to the user in their language.

1. The requested mode is: `$ARGUMENTS`. If it is empty or not one of `compact`, `default`, `full`,
   ask with AskUserQuestion (single-select): Compact (one line, no bars) · Default (two lines) · Full (three lines).
2. Run one command. It only changes `mode` in `~/.claude/jin-claude-statusline.json` and prints a preview:
   - Windows: `powershell -NoProfile -ExecutionPolicy Bypass -File "${CLAUDE_PLUGIN_ROOT}/scripts/install.ps1" -ConfigOnly -Mode <mode>`
   - macOS / Linux: `pwsh -NoProfile -File "${CLAUDE_PLUGIN_ROOT}/scripts/install.ps1" -ConfigOnly -Mode <mode>`
3. Tell the user the result. The status line picks it up on its next refresh; no restart is needed.
   If the status line was never installed, suggest `/jin-claude-statusline:setup`.

Tip for the user: a project can use its own mode by putting `"env": { "CLAUDE_SL_MODE": "full" }`
in that project's `.claude/settings.json`. The environment variable wins over this setting.
