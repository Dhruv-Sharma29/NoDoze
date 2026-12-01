#!/bin/bash
# NoDoze: keep the Mac from idle-sleeping while an AI coding agent is working.
# Built on macOS's own caffeinate. No root, no sudoers, no daemons.
#
#   nodoze.sh start [agent]  hook: hold/refresh a lock for the session in the hook JSON on stdin
#   nodoze.sh stop  [agent]  hook: release that session's lock
#   nodoze.sh hold SECONDS   manual lock, not tied to any agent (60..86400)
#   nodoze.sh status         one line per lock: agent<TAB>session<TAB>pid<TAB>elapsed
#   nodoze.sh stop-all       release every NoDoze lock
#
# Each agent lock is `caffeinate -i -t IDLE -w <agent pid>`: it ends by itself when the
# agent exits or crashes, or after IDLE seconds with no hook refresh (Esc, hangs).
# Works with any agent whose hooks send JSON with session_id (Claude Code, Codex,
# Gemini CLI) or conversation_id (Cursor) on stdin.
set -u
STATE="${NODOZE_DIR:-$HOME/.nodoze}"
IDLE="${NODOZE_IDLE_SECONDS:-$(cat "$STATE/idle-seconds" 2>/dev/null)}"
# ponytail: no hook fires during one long tool call; a single command running longer
# than IDLE can let the Mac sleep. Raise the idle timeout if that bites.
[[ "$IDLE" =~ ^[0-9]+$ ]] && (( IDLE >= 60 && IDLE <= 86400 )) || IDLE=900

is_ours() { [ "$(ps -o comm= -p "$1" 2>/dev/null)" = "/usr/bin/caffeinate" ]; }  # guards PID reuse

release() {  # $1 = pid file
  local pid; pid=$(cat "$1" 2>/dev/null)
  [[ "$pid" =~ ^[0-9]+$ ]] && is_ours "$pid" && kill "$pid" 2>/dev/null
  rm -f "$1"
}

session_file() {  # $1 = agent; reads hook JSON on stdin; prints the pid-file path or fails
  local agent="$1" input sid
  [[ "$agent" =~ ^[a-z]{1,20}$ ]] || agent=agent
  input=$(head -c 1000000)
  sid=$(printf '%s' "$input" | /usr/bin/plutil -extract session_id raw -o - - 2>/dev/null) ||
    sid=$(printf '%s' "$input" | /usr/bin/plutil -extract conversation_id raw -o - - 2>/dev/null) || return 1
  [[ "$sid" =~ ^[A-Za-z0-9_-]{1,128}$ ]] || return 1   # no path traversal via the id
  echo "$STATE/$agent.$sid.pid"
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

case "${1:-}" in
  start)
    f=$(session_file "${2:-claude}") || exit 0
    lock "$f" -t "$IDLE" -w "$(agent_pid)"
    ;;
  stop)
    f=$(session_file "${2:-claude}") || exit 0
    release "$f"
    ;;
  hold)
    s="${2:-}"; [[ "$s" =~ ^[0-9]+$ ]] && (( s >= 60 && s <= 86400 )) || { echo "hold: 60..86400 seconds" >&2; exit 2; }
    lock "$STATE/manual.manual.pid" -t "$s"
    ;;
  stop-all)
    for f in "$STATE"/*.pid; do [ -e "$f" ] && release "$f"; done
    ;;
  status)
    for f in "$STATE"/*.pid; do
      [ -e "$f" ] || continue
      pid=$(cat "$f"); name=$(basename "$f" .pid)
      if [[ "$pid" =~ ^[0-9]+$ ]] && is_ours "$pid"; then
        printf '%s\t%s\t%s\t%s\n' "${name%%.*}" "${name#*.}" "$pid" "$(ps -o etime= -p "$pid" | tr -d ' ')"
      else
        rm -f "$f"  # stale
      fi
    done
    ;;
  *) echo "usage: $0 start|stop [agent] | hold SECONDS | status | stop-all" >&2; exit 2 ;;
esac
exit 0
