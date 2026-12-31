#!/usr/bin/env bash

# Display Claude session (5h) and weekly (7d) usage, in the terminal or in the
# Xfce panel (generic monitor plugin, command: claude_usage.sh --xfce-panel)
#
# See --help for the output formats.
#
# Prints cached numbers immediately and refreshes them in the background,
# because `claude -p "/usage"` takes a few seconds. It costs no tokens.

refresh_every=300   # seconds between checks
stale_after=1200    # grey out numbers older than this
# Red: runs out before the reset at the average pace so far. Orange: above $warn.
# Without a forecast (window just started, unknown reset): red above $crit.
warn=90             # percent
crit=95             # percent
url='https://claude.ai/new#settings/usage'

cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/claude_usage"
cache="$cache_dir/usage"      # last good result: 4 lines
attempt="$cache_dir/attempt"  # mtime: last check, successful or not
mkdir -p "$cache_dir"

age() { # seconds since file was modified, huge if missing
	echo $(( $(date +%s) - $(stat -c %Y "$1" 2>/dev/null || echo 0) ))
}

refresh() {
	exec 9>"$cache_dir/lock"
	flock -n 9 || return
	touch "$attempt"

	# claude is installed via nvm, which is not in the panel's PATH
	local bin out s w sr wr
	bin="$(ls -v "$HOME"/.nvm/versions/node/*/bin/claude 2>/dev/null | tail -n 1)"
	[ -n "$bin" ] && PATH="$(dirname "$bin"):$PATH"

	cd "$cache_dir" || return
	out="$(timeout 60 claude -p "/usage" --no-session-persistence 9>&-)" || return

	s="$(grep -m1 -oP '^Current session: \K[0-9]+(?=(\.[0-9]+)?% used)' <<<"$out")"
	w="$(grep -m1 -oP '^Current week \(all models\): \K[0-9]+(?=(\.[0-9]+)?% used)' <<<"$out")"
	sr="$(grep -m1 '^Current session:' <<<"$out" | grep -oP 'resets \K.*')"
	wr="$(grep -m1 '^Current week (all models):' <<<"$out" | grep -oP 'resets \K.*')"
	[ -n "$s" ] && [ -n "$w" ] || return

	printf '%s\n' "$s" "$w" "$sr" "$wr" > "$cache.tmp" && mv "$cache.tmp" "$cache"
}

usage() {
	cat <<EOF
Usage: $(basename "$0") [OPTION]

Show Claude session (5h) and weekly (7d) usage.

  --color        colorful terminal output (default; plain if the output is
                 not a terminal or NO_COLOR is set)
  --plain        plain text without colors
  --xfce-panel   markup for the Xfce generic monitor plugin
  --refresh      only fetch new numbers, print nothing
  -h, --help     show this help
EOF
}

if [ "$#" -gt 1 ]; then
	usage >&2
	exit 2
fi
case "$1" in
	'')
		format=color
		{ [ ! -t 1 ] || [ -n "$NO_COLOR" ]; } && format=plain
		;;
	--color|--plain|--xfce-panel) format="${1#--}" ;;
	--refresh) refresh; exit ;;
	-h|--help) usage; exit ;;
	*) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
esac

if [ "$(age "$attempt")" -ge "$refresh_every" ]; then
	setsid "$0" --refresh </dev/null >/dev/null 2>&1 &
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

color_for() { # percent, time it runs out (empty if no forecast), reset time
	if [ "$1" -ge 100 ] || { [ -n "$2" ] && [ "$2" -lt "$3" ]; } \
		|| { [ -z "$2" ] && [ "$1" -ge "$crit" ]; }; then
		echo '#e53935'
	elif [ "$1" -ge "$warn" ]; then
		echo '#fb8c00'
	fi
}

colored() { # same arguments as color_for
	local color
	color="$(color_for "$@")"
	if [ -n "$color" ]; then
		echo "<span foreground='$color'>$1%</span>"
	else
		echo "$1%"
	fi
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
			'#fb8c00') ansi=33 ;;
			'#888888') ansi=37 ;;
			*) ansi=34 ;;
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
	bar "$2" "${color:-#4a90e2}" "$pos"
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

if [ -s "$cache" ]; then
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

if [ "$format" != xfce-panel ]; then
	echo "$tool"
	exit
fi

echo "<txt>$txt</txt>"
echo "<txtclick>xdg-open $url</txtclick>"
echo "<tool>$tool</tool>"
