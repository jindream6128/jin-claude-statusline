---
name: theme
description: Switch the jin-claude-statusline color theme (auto / latte / frappe / macchiato / mocha). Mode and hidden items are kept.
argument-hint: "<auto|latte|frappe|macchiato|mocha>"
disable-model-invocation: true
allowed-tools: AskUserQuestion
---

# Switch the status line theme

Talk to the user in their language.

1. The requested theme is: `$ARGUMENTS`. If it is empty or not one of `auto`, `latte`, `frappe`, `macchiato`, `mocha`,
   ask with AskUserQuestion (single-select): Auto (follows the Claude Code light/dark theme) · Mocha (dark) ·
   Frappé / Macchiato (dark, softer; ask again which one) · Latte (light).
2. Run one command. It only changes `theme` in `~/.claude/jin-claude-statusline.json` and prints a preview:
   - Windows: `powershell -NoProfile -ExecutionPolicy Bypass -File "${CLAUDE_PLUGIN_ROOT}/scripts/install.ps1" -ConfigOnly -Theme <theme>`
   - macOS / Linux: `pwsh -NoProfile -File "${CLAUDE_PLUGIN_ROOT}/scripts/install.ps1" -ConfigOnly -Theme <theme>`
3. Tell the user the result. The status line picks it up on its next refresh; no restart is needed.
   If the status line was never installed, suggest `/jin-claude-statusline:setup`.
