# AGENTS.md

`claude_usage.sh` shows Claude session (5h) and weekly (7d) limit usage, from
`claude -p "/usage"`, in the terminal or as an Xfce generic monitor (genmon)
plugin. Single Bash script, no build/test/CI. Public repo: keep machine specifics
(genmon plugin IDs, account folders, emails) out of the script and docs.

## Layout of the script

- Top: tunables (`refresh_every`, `stale_after`, `green`/`warn`/`fast`).
- Functions act on globals set by `use_account DIR` (`dir`, `cache_dir`, `cache`,
  `attempt`, `account`). The main loop calls it per account before `show_account`.
- `refresh()` is a subshell on purpose: lock fd, `cd` and `CLAUDE_CONFIG_DIR`
  stay inside. `flock -n` fails → wait on the lock and exit, no second `claude` call.
  `--refresh` takes its own early path in the main loop (after parsing, before
  the formatting code).
- `show_account` sets `txt` (panel `<txt>`, with markup) and `tool` (popup /
  terminal text). `details` is one limit's block, `colored` the panel numbers.
  `bar` dispatches to `panel_bar` (markup) or `terminal_bar` (ANSI/plain).
- `color_for percent empty_epoch reset_epoch` returns one hex color, used for
  both the number and the bar fill. `terminal_bar` maps those hex values to ANSI
  colors in a `case` — update both when changing colors. Stale numbers override
  the color to grey in `details`.
- `reset_epoch` parses claude's reset text (with timezone in parens) and fixes
  the omitted year around New Year. `empty_epoch` projects when the limit runs
  out; it prints nothing in the first 5% of a window.
- `opencode_dirs` reads the accounts from `opencode api get /api/config` with jq.
- Cache: `${XDG_CACHE_HOME:-~/.cache}/claude_usage` for the default account,
  `accounts/<first 16 hex of sha256 of the folder>` for others. `usage` is 4
  lines (session %, week %, session reset, week reset), `attempt` mtime is the
  last check, `account` holds `signed-out` or the plan name.

## Xfce panel specifics

- Output is genmon 4.1.1 markup: `<txt>`, `<txtclick>`, `<tool>`. The popup text
  is Pango markup (`<b>`, `<span foreground/background/font_family/size>`).
- Bars are 101 monospace spaces (one per percent) with background colors,
  `size='4096'` with a half-height `size='2048'` line so the bar is about half
  the line height. The marker is a white cell repeated on the lines above and
  below. The last cell uses color `end` so it always closes the run.
- `<txtclick>` is split by genmon like a shell but it understands only simple
  quotes. `click_command` builds it: the script's realpath, `--refresh`, every
  shown account as `--config-dir`, and `--redraw-panel ID` when available.
  `panel_id` reads `/proc/$PPID/cmdline` (`wrapper-2.0 .../libgenmon.so ID ...`).
- `--redraw-panel` runs `xfce4-panel --plugin-event=genmon-ID:refresh:bool:true`.
  `--refresh` exits 1 when `--redraw-panel` is not given (`[ -n "$redraw" ] &&`
  as the last command before `exit`).
- genmon 4.1.1 stores its command in `~/.config/xfce4/panel/genmon-ID.rc` and
  the running plugin writes its in-memory config back, so editing the file alone
  gets overwritten. Edit it, then immediately `kill -USR1` the wrapper-2.0
  process for that plugin: the panel restarts only that plugin, no dialog.
  The plugin's refresh event is `xfce4-panel --plugin-event=genmon-ID:refresh:bool:true`.

## Testing without touching real caches

- `bash -n claude_usage.sh`. shellcheck is not installed; `npx --yes shellcheck`
  from /tmp/opencode works.
- Test outputs against a fake cache: `XDG_CACHE_HOME=/tmp/...`, write
  `claude_usage/usage` (4 lines) and `claude_usage/attempt` (touch it fresh, so
  no background `--refresh` starts).
- Functions can be sourced without running main: take lines up to the main
  parsing (`main_dir=` …) and the function definitions needed. `claude -p
  "/usage"` costs no tokens but takes seconds — don't call it repeatedly.
- To see the popup markup, render the `<tool>` content in a GTK3 label with a
  dark CSS background (no need to hover the panel). Screenshots in
  `screenshots/` are rendered that way from sample data, in UTC. Regenerate
  them when the popup or terminal output or colors change.

## README / docs

- `usage()` in the script and the README option tables must match; update both
  when adding options. Commit messages are short and imperative.
