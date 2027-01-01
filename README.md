# claude-usage

Bash script that shows how much of your Claude session (5h) and weekly (7d)
limits you have used, in the terminal or in the Xfce panel.

Popup in the Xfce panel:

![Panel popup with progress bars](screenshots/xfce-panel.png)

Terminal:

![Terminal output with progress bars](screenshots/terminal.png)

(Rendered with sample data.)

- The bar shows the used percentage, the white marker how much of the time
  window has passed. If the bar is past the marker, you are using the limit
  faster than time passes.
- Green: below 50% used, and at the average pace so far the limit lasts until
  the reset. Yellow: 50% or more, or the limit runs out before the reset at
  that pace. Red: 85% or more, or it runs out before the reset with 80% or
  more used. Grey: outdated numbers.

## Requirements

- Linux with Bash and the GNU tools (`date`, `grep`, `sed`, `stat`, `timeout`),
  plus `flock` and `setsid` from util-linux
- [Claude Code](https://code.claude.com/docs), logged in with a Claude subscription.
  `claude` has to be in the `PATH` or installed with nvm.
- For the panel: `xfce4-genmon-plugin`
- For `--opencode`: [OpenCode](https://opencode.ai) and `jq`

## Install

```sh
git clone https://github.com/jhotadhari/claude-usage.git
ln -s "$PWD/claude-usage/claude_usage.sh" ~/bin/claude_usage.sh
```

`~/bin` has to be in your `PATH`. Any other directory in it works too.

## Usage

```
claude_usage.sh [OPTION]...
```

| Option | Output |
|---|---|
| `--color` | colorful terminal output (default; plain if the output is not a terminal or `NO_COLOR` is set) |
| `--plain` | plain text without colors |
| `--xfce-panel` | markup for the Xfce generic monitor plugin |
| `--refresh` | only fetch new numbers, print nothing |
| `--redraw-panel ID` | with `--refresh`: then redraw the generic monitor with this ID (used by the click in the panel) |
| `-h`, `--help` | show the help |

### Several accounts

By default the script shows the account that `claude` uses. To show others:

| Option | Accounts |
|---|---|
| `--config-dir DIR` | the one signed in with `CLAUDE_CONFIG_DIR=DIR`, can be used several times |
| `--opencode` | all accounts in the [OpenCode config](https://opencode.ai/docs/claude-agent) |

```sh
claude_usage.sh --config-dir ~/.claude --config-dir ~/.claude-2
```

Both can be combined with each other and with the output options. `--opencode`
reads the global config and that of the current directory.

### Xfce panel

Add a *Generic Monitor* to the panel and set its command to:

```
claude_usage.sh --xfce-panel
```

Use the full path if the panel doesn't find the script. Hover to see the popup,
click to fetch new numbers. That takes a few seconds.

## How it works

The numbers come from `claude -p "/usage"`, which takes a few seconds but costs
no tokens. The script therefore prints the last saved numbers immediately and
refreshes them in the background if they are older than 5 minutes. On the very
first run there is nothing to show yet, so run it again a few seconds later.

The numbers are saved in `~/.cache/claude_usage`, separately for each account. The intervals and the
percentages for the colors are set at the top of the script (`green`, `warn`,
`fast`).

It reads the text output of Claude Code, so it can break if that changes.

This is not an official Anthropic project.

## License

[MIT](LICENSE)
