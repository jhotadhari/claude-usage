#!/usr/bin/env bash

# Display Claude session (5h) and weekly (7d) usage, in the terminal or in the
# Xfce panel (generic monitor plugin, command: claude_usage.sh --xfce-panel)
#
# See --help for the output formats and how to show several accounts.
#
# Prints cached numbers immediately and refreshes them in the background,
# because `claude -p "/usage"` takes a few seconds. It costs no tokens.

refresh_every=300   # seconds between checks
signed_out_every=30 # same, for accounts that are not signed in
stale_after=1200    # grey out numbers older than this
# At the average pace so far, the limit runs out before the reset or not.
# Green: below $green, and it lasts until the reset.
# Yellow: above $green, or it runs out before the reset.
# Red: above $warn, or it runs out before the reset and above $fast. At 100% always.
# Early in a window there is no forecast yet (window just started, unknown reset).
green=50            # percent
warn=85             # percent
fast=80             # percent, with a forecast that runs out before the reset

cache_root="${XDG_CACHE_HOME:-$HOME/.cache}/claude_usage"
default_dir="$HOME/.claude"

age() { # seconds since file was modified, huge if missing
	echo $(( $(date +%s) - $(stat -c %Y "$1" 2>/dev/null || echo 0) ))
}

# Absolute path of a Claude config folder. Expands ~, keeps symlinks.
config_dir() {
	local dir="$1"
	case "$dir" in
		'~') dir="$HOME" ;;
		'~/'*) dir="$HOME/${dir#'~/'}" ;;
	esac
	realpath -ms -- "$dir"
}

short_dir() { # config folder with ~ for the home directory
	case "$1" in
		"$HOME"/*) echo "~${1#"$HOME"}" ;;
		*) echo "$1" ;;
	esac
}

# Select the account that the functions below work with. $1 config folder
use_account() {
	dir="$1"
	cache_dir="$cache_root"
	[ "$dir" != "$default_dir" ] \
		&& cache_dir="$cache_root/accounts/$(sha256sum <<<"$dir" | cut -c 1-16)"
	cache="$cache_dir/usage"      # last good result: 4 lines
	attempt="$cache_dir/attempt"  # mtime: last check, successful or not
	account="$cache_dir/account"  # "signed-out" or the plan, e.g. "pro"
	mkdir -p "$cache_dir"
}

# claude and opencode may be installed via nvm, which is not in the panel's PATH
add_nvm_path() { # command
	local bin
	bin="$(ls -v "$HOME"/.nvm/versions/node/*/bin/"$1" 2>/dev/null | tail -n 1)"
	[ -n "$bin" ] && PATH="$(dirname "$bin"):$PATH"
}

# Runs in a subshell, so that lock, directory and environment stay separate
refresh() (
	[ -d "$dir" ] || exit
	exec 9>"$cache_dir/lock"
	if ! flock -n 9; then
		# Another process is fetching already, its numbers are as good
		flock -w 100 9
		exit
	fi
	touch "$attempt"

	add_nvm_path claude
	# Claude Code looks for .claude.json in another place if the variable is
	# set, even if it is set to the default folder
	if [ "$dir" = "$default_dir" ]; then
		unset CLAUDE_CONFIG_DIR
	else
		export CLAUDE_CONFIG_DIR="$dir"
	fi
	cd "$cache_dir" || exit

	auth="$(timeout 30 claude auth status 9>&-)"
	if grep -qP '"loggedIn":\s*false' <<<"$auth"; then
		echo signed-out > "$account"
		exit
	fi
	grep -m1 -oP '"subscriptionType":\s*"\K[^"]+' <<<"$auth" > "$account"

	out="$(timeout 60 claude -p "/usage" --no-session-persistence 9>&-)" || exit

	s="$(grep -m1 -oP '^Current session: \K[0-9]+(?=(\.[0-9]+)?% used)' <<<"$out")"
	w="$(grep -m1 -oP '^Current week \(all models\): \K[0-9]+(?=(\.[0-9]+)?% used)' <<<"$out")"
	sr="$(grep -m1 '^Current session:' <<<"$out" | grep -oP 'resets \K.*')"
	wr="$(grep -m1 '^Current week (all models):' <<<"$out" | grep -oP 'resets \K.*')"
	[ -n "$s" ] && [ -n "$w" ] || exit

	printf '%s\n' "$s" "$w" "$sr" "$wr" > "$cache.tmp" && mv "$cache.tmp" "$cache"
)

# Config folders of the accounts that OpenCode uses, one per line.
# Without a configDir, OpenCode uses the default account.
opencode_dirs() {
	local json
	command -v jq >/dev/null || return
	add_nvm_path opencode
	json="$(timeout 10 opencode api get /api/config 2>/dev/null)" || return
	jq -r --arg default "$main_dir" '
		[.[] | .info.providers?["claude-agent"]? // empty] as $p
		| ([$p[] | .settings?.configDir? // empty] | last // $default),
		  ($p[] | .models? // {} | .[] | .settings?.configDir? // empty)
		| if type == "array" then .[] else . end
		| strings
	' <<<"$json" 2>/dev/null
}

usage() {
	cat <<EOF
Usage: $(basename "$0") [OPTION]...

Show Claude session (5h) and weekly (7d) usage.

Output:
  --color            colorful terminal output (default; plain if the output is
                     not a terminal or NO_COLOR is set)
  --plain            plain text without colors
  --xfce-panel       markup for the Xfce generic monitor plugin
  --refresh          only fetch new numbers, print nothing
  --redraw-panel ID  with --refresh: then redraw the generic monitor with this
                     ID. A click on the panel text uses this.
  -h, --help         show this help

Accounts (default: the one that claude uses):
  --config-dir DIR   account signed in with CLAUDE_CONFIG_DIR=DIR, can be
                     used several times
  --opencode         all accounts in the OpenCode config (needs opencode, jq)
EOF
}

main_dir="$(config_dir "${CLAUDE_CONFIG_DIR:-$default_dir}")"
format=color
{ [ ! -t 1 ] || [ -n "$NO_COLOR" ]; } && format=plain
dirs=()
opencode=0
only_refresh=0
redraw=
note=
while [ "$#" -gt 0 ]; do
	case "$1" in
		--color|--plain|--xfce-panel) format="${1#--}" ;;
		--refresh) only_refresh=1 ;;
		--redraw-panel)
			shift
			redraw="$1"
			[[ "$redraw" =~ ^[0-9]+$ ]] || { echo "--redraw-panel needs a plugin ID" >&2; exit 2; }
			;;
		--opencode) opencode=1 ;;
		--config-dir|--config-dir=*)
			if [ "$1" = --config-dir ]; then
				shift
				value="$1"
			else
				value="${1#*=}"
			fi
			[ -n "$value" ] || { echo "--config-dir needs a folder" >&2; exit 2; }
			dirs+=("$(config_dir "$value")")
			;;
		-h|--help) usage; exit ;;
		*) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
	esac
	shift
done

# Name the accounts only if they were asked for
named=0
{ [ "${#dirs[@]}" -gt 0 ] || [ "$opencode" = 1 ]; } && named=1

if [ "$opencode" = 1 ]; then
	found="$(opencode_dirs)"
	if [ -n "$found" ]; then
		while IFS= read -r value; do
			dirs+=("$(config_dir "$value")")
		done <<<"$found"
	else
		note="Could not read the accounts from OpenCode"
	fi
fi
[ "${#dirs[@]}" -eq 0 ] && dirs=("$main_dir")

# Every account only once, in the given order
declare -A seen
unique=()
for value in "${dirs[@]}"; do
	[ -n "${seen[$value]}" ] && continue
	seen[$value]=1
	unique+=("$value")
done
dirs=("${unique[@]}")

if [ "$only_refresh" = 1 ]; then
	for value in "${dirs[@]}"; do
		use_account "$value"
		refresh &
	done
	wait
	[ -n "$redraw" ] && xfce4-panel --plugin-event="genmon-$redraw:refresh:bool:true"
	exit
fi

# Escape text for the panel markup
escape() {
	if [ "$format" != xfce-panel ]; then echo "$1"; return; fi
	sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' <<<"$1"
}

bold() {
	case "$format" in
		xfce-panel) echo "<b>$1</b>" ;;
		color) printf '\e[1m%s\e[0m\n' "$1" ;;
		*) echo "$1" ;;
	esac
}

# $1 percent, $2 time it runs out (empty if no forecast), $3 reset time
color_for() {
	local runs_out=0
	[ -n "$2" ] && [ "$2" -lt "$3" ] && runs_out=1
	if [ "$1" -ge 100 ] || [ "$1" -ge "$warn" ] || { [ $runs_out = 1 ] && [ "$1" -ge "$fast" ]; }; then
		echo '#e53935'
	elif [ "$1" -ge "$green" ] || [ $runs_out = 1 ]; then
		echo '#fdd835'
	else
		echo '#43a047'
	fi
}

colored() { # same arguments as color_for
	echo "<span foreground='$(color_for "$@")'>$1%</span>"
}

# Progress bar, see panel_bar for the arguments
bar() {
	if [ "$format" = xfce-panel ]; then
		panel_bar "$@"
	else
		terminal_bar "$@"
	fi
}

# 50 characters, so 2 percent each
terminal_bar() {
	local pos="$3" i line= fill='#' track='-' marker='|' ansi
	if [ "$format" = color ]; then
		case "$2" in
			'#e53935') ansi=31 ;;
			'#fdd835') ansi=33 ;;
			'#43a047') ansi=32 ;;
			'#888888') ansi=37 ;;
		esac
		fill=$'\e['"${ansi}m█"
		track=$'\e[90m░'
		marker=$'\e[0;1m┃\e[0m'
	fi
	for (( i = 0; i < 50; i++ )); do
		if [ -n "$pos" ] && [ "$i" -eq $(( pos / 2 )) ]; then line+="$marker"
		elif [ $(( i * 2 )) -lt "$1" ]; then line+="$fill"
		else line+="$track"
		fi
	done
	if [ "$format" = color ]; then
		printf '%s\e[0m\n' "$line"
	else
		echo "[$line]"
	fi
}

# Bar for the tooltip: tiny monospace spaces with a background color,
# one per percent. The white marker shows how much of the window has passed.
# $1 percent, $2 fill color, $3 marker position in percent (empty for none)
panel_bar() {
	local used="$1" pos="$3" i c prev= run= line= tick=
	[ "$used" -gt 100 ] && used=100
	for (( i = 0; i <= 100; i++ )); do
		if [ "$i" -eq 100 ]; then c=end
		elif [ "$i" = "$pos" ]; then c='#ffffff'
		elif [ "$i" -lt "$used" ]; then c="$2"
		else c='#4a4a4a'
		fi
		if [ "$c" != "$prev" ] && [ -n "$run" ]; then
			line+="<span background='$prev'>$run</span>"
			run=
		fi
		run+=' '
		prev="$c"
	done
	# The marker sticks out above and below the bar
	tick=' '
	[ -n "$pos" ] && tick="$(printf '%*s' "$pos" '')<span background='#ffffff'> </span>"
	echo "<span font_family='monospace' size='4096'><span size='2048'> </span>"
	echo "$tick"
	echo "$line"
	echo "$tick</span>"
}

duration() { # seconds
	local m=$(( $1 / 60 ))
	if [ "$m" -ge 1440 ]; then
		echo "$(( m / 1440 ))d $(( m % 1440 / 60 ))h"
	elif [ "$m" -ge 60 ]; then
		echo "$(( m / 60 ))h $(( m % 60 ))m"
	else
		echo "${m}m"
	fi
}

# Epoch of a reset time as printed by claude, e.g. "Jan 5, 2027, 7am (Europe/Berlin)".
# Prints nothing if it can't be read.
reset_epoch() {
	local tz when reset now
	tz="$(grep -oP '\(\K[^)]+' <<<"$1")"
	when="$(sed -e 's/ *(.*//' -e 's/ at / /' -e 's/,//g' <<<"$1")"
	[ -n "$when" ] || return
	reset="$(TZ="${tz:-$TZ}" date -d "$when" +%s 2>/dev/null)" || return
	# claude omits the current year, so around New Year it can be off by one
	now="$(date +%s)"
	if [ $(( now - reset )) -gt 15552000 ]; then
		reset="$(TZ="${tz:-$TZ}" date -d "$when 1 year" +%s)"
	elif [ $(( reset - now )) -gt 15552000 ]; then
		reset="$(TZ="${tz:-$TZ}" date -d "$when 1 year ago" +%s)"
	fi
	echo "$reset"
}

# Epoch when the limit runs out at the average pace so far.
# $1 percent, $2 window in seconds, $3 reset epoch, $4 epoch of the numbers.
# Prints nothing in the first 5% of the window, where the pace says little.
empty_epoch() {
	[ -n "$3" ] && [ "$1" -gt 0 ] || return
	local start=$(( $3 - $2 ))
	local elapsed=$(( $4 - start ))
	[ "$elapsed" -ge $(( $2 / 20 )) ] && [ "$4" -lt "$3" ] || return
	echo $(( start + elapsed * 100 / $1 ))
}

# Text block for one limit. $1 name, $2 percent, $3 window in seconds,
# $4 reset time as printed by claude, $5 reset epoch, $6 epoch it runs out
details() {
	local now left passed= pos= color
	now="$(date +%s)"
	if [ -n "$5" ]; then
		left=$(( $5 - now ))
		if [ "$left" -gt 0 ] && [ "$left" -le "$3" ]; then
			passed=$(( $3 - left ))
			pos=$(( passed * 100 / $3 ))
		fi
	fi
	color="$(color_for "$2" "$6" "$5")"
	[ "$stale" = 1 ] && color='#888888'

	bold "$1: $2% used"
	bar "$2" "${color:-#888888}" "$pos"
	if [ -z "$5" ]; then
		echo "Resets: $(escape "${4:-unknown}")"
		return
	fi
	[ -n "$passed" ] && echo "Now: $(duration "$passed") of $(( $3 >= 86400 ? $3 / 86400 : $3 / 3600 ))$([ "$3" -ge 86400 ] && echo d || echo h)"
	echo "Resets: $(date -d "@$5" '+%a %d %b, %H:%M %Z')$([ "$left" -gt 0 ] && echo " (in $(duration "$left"))")"
	if [ "$left" -le 0 ]; then
		echo "Already reset, waiting for new numbers"
	elif [ "$2" -ge 100 ]; then
		echo "Limit reached"
	elif [ -n "$6" ] && [ "$6" -ge "$5" ]; then
		echo "At this pace: lasts until the reset"
	elif [ -n "$6" ] && [ "$6" -le "$now" ]; then
		echo "At this pace: empty about now"
	elif [ -n "$6" ]; then
		echo "At this pace: empty around $(date -d "@$6" '+%a %H:%M %Z')"
	fi
}

# Sets txt (panel text) and tool (details) for the selected account
show_account() {
	local state every s w sr wr at s_reset w_reset s_empty w_empty updated stale name login
	state="$(cat "$account" 2>/dev/null)"
	every="$refresh_every"
	[ "$state" = signed-out ] && every="$signed_out_every"
	if [ -d "$dir" ] && [ "$(age "$attempt")" -ge "$every" ]; then
		setsid "$0" --refresh --config-dir "$dir" </dev/null >/dev/null 2>&1 &
	fi

	if [ ! -d "$dir" ] || [ "$state" = signed-out ]; then
		login='claude auth login'
		[ "$dir" != "$default_dir" ] && login="CLAUDE_CONFIG_DIR=$(printf %q "$dir") $login"
		txt="<span foreground='#888888'>signed out</span>"
		tool="Not signed in. To sign in, run:
$(escape "$login")"
		state=
	elif [ -s "$cache" ]; then
		{ read -r s; read -r w; read -r sr; read -r wr; } < "$cache"
		at="$(stat -c %Y "$cache")"
		s_reset="$(reset_epoch "$sr")"
		w_reset="$(reset_epoch "$wr")"
		s_empty="$(empty_epoch "$s" 18000 "$s_reset" "$at")"
		w_empty="$(empty_epoch "$w" 604800 "$w_reset" "$at")"
		updated="Updated: $(date -r "$cache" '+%a %H:%M %Z')"
		stale=0
		if [ "$(age "$cache")" -ge "$stale_after" ]; then
			stale=1
			txt="<span foreground='#888888'>5h $s% · 7d $w%</span>"
			updated="$updated (outdated)"
		else
			txt="5h $(colored "$s" "$s_empty" "$s_reset") · 7d $(colored "$w" "$w_empty" "$w_reset")"
		fi
		tool="$(details Session "$s" 18000 "$sr" "$s_reset" "$s_empty")

$(details Week "$w" 604800 "$wr" "$w_reset" "$w_empty")

$updated"
	else
		txt="<span foreground='#888888'>5h ? · 7d ?</span>"
		tool="No Claude usage data yet"
	fi

	if [ "$named" = 1 ]; then
		name="$(short_dir "$dir")${state:+ ($state)}"
		tool="$(bold "$(escape "$name")")
$tool"
	fi
}

# ID of the generic monitor that runs this script, empty if it can't be found.
# Its process is: wrapper-2.0 .../libgenmon.so ID ...
panel_id() {
	local args
	mapfile -d '' -t args 2>/dev/null < "/proc/$PPID/cmdline"
	[[ "${args[1]}" == */libgenmon.so && "${args[2]}" =~ ^[0-9]+$ ]] && echo "${args[2]}"
}

# Command for a click on the panel text: refresh the shown accounts
click_command() {
	local id arg line=
	local -a cmd=("$(realpath -s -- "$0")" --refresh)
	for arg in "${dirs[@]}"; do
		cmd+=(--config-dir "$arg")
	done
	id="$(panel_id)"
	[ -n "$id" ] && cmd+=(--redraw-panel "$id")
	# The panel splits the command like a shell, but knows only simple quotes
	for arg in "${cmd[@]}"; do
		line+="${line:+ }'${arg//\'/\'\\\'\'}'"
	done
	echo "$line"
}

all_txt=
all_tool=
for value in "${dirs[@]}"; do
	use_account "$value"
	show_account
	all_txt+="${all_txt:+ | }$txt"
	all_tool+="${all_tool:+$'\n\n\n'}$tool"
done
[ -n "$note" ] && all_tool+=$'\n\n'"$note"

if [ "$format" != xfce-panel ]; then
	echo "$all_tool"
	exit
fi

echo "<txt>$all_txt</txt>"
echo "<txtclick>$(click_command)</txtclick>"
echo "<tool>$all_tool</tool>"
