#!/bin/bash
# NoDoze: keep the Mac from idle-sleeping while an AI coding agent is working.
# Built on macOS's own caffeinate. No root and no daemons, except opt-in lid-closed mode.
#
#   nodoze.sh start [agent]  hook: hold/refresh a lock for the session in the hook JSON on stdin
#   nodoze.sh stop  [agent]  hook: release that session's lock
#   nodoze.sh hold SECONDS   manual lock, not tied to any agent (60..86400)
#   nodoze.sh status         one line per lock: agent<TAB>session<TAB>pid<TAB>elapsed<TAB>folder
#   nodoze.sh stop-all       release every NoDoze lock
#   nodoze.sh lid-sync       lid-closed mode: set `pmset disablesleep` to match the locks
#
# Each agent lock is `caffeinate -i -t IDLE -w <agent pid>`: it ends by itself when the
# agent exits or crashes, or after IDLE seconds with no hook refresh (Esc, hangs).
# Works with any agent whose hooks send JSON with session_id (Claude Code, Codex),
# conversation_id (Cursor) or conversationId (agy) on stdin.
#
# Lid-closed mode is on only while the sudoers rule the app installs exists ($LID_RULE).
# That rule allows exactly `pmset -a disablesleep 0|1`. disablesleep is a system setting
# that outlives this script, so a guard process re-checks every LID_POLL seconds and turns
# it off once no lock is left, the battery is low, Low Power Mode is on or the Mac is hot.
set -u
STATE="${NODOZE_DIR:-$HOME/.nodoze}"
IDLE="${NODOZE_IDLE_SECONDS:-$(cat "$STATE/idle-seconds" 2>/dev/null)}"
# ponytail: no hook fires during one long tool call; a single command running longer
# than IDLE can let the Mac sleep. Raise the idle timeout if that bites.
[[ "$IDLE" =~ ^[0-9]+$ ]] && (( IDLE >= 60 && IDLE <= 86400 )) || IDLE=900
LID_RULE="${NODOZE_LID_RULE:-/etc/sudoers.d/nodoze}"
PMSET="${NODOZE_PMSET:-/usr/bin/pmset}"   # the sudoers rule only matches /usr/bin/pmset
SUDO="${NODOZE_SUDO-sudo -n}"             # tests set it empty
LID_POLL="${NODOZE_LID_POLL:-30}"; [[ "$LID_POLL" =~ ^[0-9]+$ ]] && (( LID_POLL >= 1 )) || LID_POLL=30
LID_MIN_BATTERY=20  # ponytail: fixed cutoff; make it a setting if 20% is wrong for someone

is_ours() { [ "$(ps -o comm= -p "$1" 2>/dev/null)" = "/usr/bin/caffeinate" ]; }  # guards PID reuse

release() {  # $1 = pid file
  local pid; pid=$(cat "$1" 2>/dev/null)
  [[ "$pid" =~ ^[0-9]+$ ]] && is_ours "$pid" && kill "$pid" 2>/dev/null
  rm -f "$1" "${1%.pid}.dir"
}

json() {  # $1 = key path; reads $input
  printf '%s' "$input" | /usr/bin/plutil -extract "$1" raw -o - - 2>/dev/null
}

session_file() {  # $1 = agent; uses the hook JSON in $input; prints the pid-file path or fails
  local agent="$1" sid
  [[ "$agent" =~ ^[a-z]{1,20}$ ]] || agent=agent
  for key in session_id conversation_id conversationId; do
    sid=$(json "$key") && break
  done
  [[ "$sid" =~ ^[A-Za-z0-9_-]{1,128}$ ]] || return 1   # no path traversal via the id
  echo "$STATE/$agent.$sid.pid"
}

save_folder() {  # $1 = pid file; stores the session's folder name, shown next to the agent in status
  local d; d=$(json cwd || json workspace_roots.0) || return 0   # Cursor: workspace_roots
  d="${d%/}"; d="${d##*/}"
  # Shown in the app and in tab-separated status: one plain name, no control characters.
  [[ ${#d} -ge 1 && ${#d} -le 64 && "$d" != "." && "$d" != ".." && ! "$d" =~ [[:cntrl:]] ]] || return 0
  printf '%s' "$d" > "${1%.pid}.dir"
}

agent_pid() {  # the process that ran this hook; skip a `sh -c` wrapper if there is one
  local p=$PPID
  case "$(ps -o comm= -p "$p" 2>/dev/null)" in
    sh|bash|zsh|dash|-*sh|*/sh|*/bash|*/zsh|*/dash) p=$(ps -o ppid= -p "$p" | tr -d ' ') ;;
  esac
  echo "$p"
}

lock() {  # $1 = pid file, rest = caffeinate args
  local f="$1"; shift
  mkdir -p "$STATE" && chmod 700 "$STATE"
  release "$f"
  nohup /usr/bin/caffeinate -i "$@" </dev/null >/dev/null 2>&1 &
  echo $! > "$f"
}

locks() {  # one line per live lock; drops stale pid files
  local f pid name
  for f in "$STATE"/*.pid; do
    [ -e "$f" ] || continue
    pid=$(cat "$f"); name=$(basename "$f" .pid)
    if [[ "$pid" =~ ^[0-9]+$ ]] && is_ours "$pid"; then
      printf '%s\t%s\t%s\t%s\t%s\n' "${name%%.*}" "${name#*.}" "$pid" "$(ps -o etime= -p "$pid" | tr -d ' ')" \
        "$(cat "${f%.pid}.dir" 2>/dev/null)"
    else
      rm -f "$f" "${f%.pid}.dir"
    fi
  done
}

power_ok() {  # not hot; and on AC, or on battery >= LID_MIN_BATTERY% outside Low Power Mode
  local batt pct
  # ponytail: thermal text matched from pmset's documented fields, not seen hot on this Mac
  "$PMSET" -g therm 2>/dev/null | grep -qE 'level[[:space:]]*=[[:space:]]*[1-9]|CPU_Speed_Limit[[:space:]]*=[[:space:]]*[0-9]{1,2}$' && return 1
  batt=$("$PMSET" -g batt 2>/dev/null)
  case "$batt" in *"'AC Power'"*) return 0 ;; esac
  "$PMSET" -g 2>/dev/null | grep -qE '^ *lowpowermode +1' && return 1
  pct=$(printf '%s' "$batt" | grep -oE '[0-9]+%' | head -1 | tr -d %)
  [[ "$pct" =~ ^[0-9]+$ ]] && (( pct >= LID_MIN_BATTERY ))
}

lid_sync() {  # sets disablesleep to what it should be; succeeds while it should stay on
  [ -e "$LID_RULE" ] || return 1
  local want=0 have=0
  [ -n "$(locks)" ] && power_ok && want=1
  "$PMSET" -g 2>/dev/null | grep -qE '^ *SleepDisabled[[:space:]]+1' && have=1
  [ "$want" = "$have" ] || $SUDO "$PMSET" -a disablesleep "$want" >/dev/null 2>&1
  [ "$want" = 1 ]
}

lid_guard() {  # sync now; if sleep is now disabled, make sure one guard is watching
  lid_sync || return 0
  local g; g=$(cat "$STATE/lid-guard" 2>/dev/null)
  [[ "$g" =~ ^[0-9]+$ ]] && ps -o args= -p "$g" 2>/dev/null | grep -q 'nodoze.sh lid-guard' && return 0
  nohup /bin/bash "$0" lid-guard </dev/null >/dev/null 2>&1 &
  echo $! > "$STATE/lid-guard"   # not *.pid: it isn't a lock
}

case "${1:-}" in
  start)
    input=$(head -c 1000000)
    f=$(session_file "${2:-claude}") || exit 0
    lock "$f" -t "$IDLE" -w "$(agent_pid)"
    save_folder "$f"
    lid_guard
    ;;
  stop)
    input=$(head -c 1000000)
    f=$(session_file "${2:-claude}") || exit 0
    release "$f"
    lid_sync
    ;;
  hold)
    s="${2:-}"; [[ "$s" =~ ^[0-9]+$ ]] && (( s >= 60 && s <= 86400 )) || { echo "hold: 60..86400 seconds" >&2; exit 2; }
    lock "$STATE/manual.manual.pid" -t "$s"
    lid_guard
    ;;
  stop-all)
    for f in "$STATE"/*.pid; do [ -e "$f" ] && release "$f"; done
    lid_sync
    ;;
  status) locks ;;
  lid-sync) lid_guard ;;
  lid-guard)
    while :; do
      while lid_sync; do sleep "$LID_POLL"; done
      rm -f "$STATE/lid-guard"
      lid_sync || break   # a lock taken while this guard was leaving: keep guarding
      echo $$ > "$STATE/lid-guard"
    done
    ;;
  *) echo "usage: $0 start|stop [agent] | hold SECONDS | status | stop-all | lid-sync" >&2; exit 2 ;;
esac
exit 0
