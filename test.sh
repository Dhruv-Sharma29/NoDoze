#!/bin/bash
# Self-check for nodoze.sh. Run: ./test.sh   (macOS only, no sudo, ~6s)
set -u
S="$(cd "$(dirname "$0")" && pwd)/skills/nodoze/nodoze.sh"
export NODOZE_DIR; NODOZE_DIR=$(mktemp -d)
trap '"$S" stop-all; rm -rf "$NODOZE_DIR"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
J='{"session_id":"test-sess_1","hook_event_name":"PreToolUse"}'
F="$NODOZE_DIR/claude.test-sess_1.pid"

# A long-lived stand-in for an agent: runs the hook command as its child, then keeps living.
# $1 = shell command line (so we can test both direct exec and an `sh -c` wrapper).
fake_agent() { perl -e 'open(my $h, "|-", "/bin/sh", "-c", $ARGV[0]) or die; print $h $ENV{J}; close $h; sleep 30' "$1" & }

J="$J" fake_agent "'$S' start"; AG=$!; sleep 1
P1=$(cat "$F" 2>/dev/null) || fail "start wrote no pid file"
[ "$(ps -o comm= -p "$P1")" = /usr/bin/caffeinate ] || fail "start did not launch caffeinate"
pmset -g assertions | grep -q "pid $P1(caffeinate).*PreventUserIdleSystemSleep" || fail "no idle-sleep assertion"
ps -o args= -p "$P1" | grep -q -- "-w $AG" || fail "lock not tied to the agent pid (sh -c wrapper not skipped?)"
"$S" status | grep -q "^claude	test-sess_1	$P1	" || fail "status line wrong: $("$S" status)"

# Refresh replaces the lock, never stacks it.
printf '%s' "$J" | "$S" start; P2=$(cat "$F")
[ "$P1" != "$P2" ] && ! kill -0 "$P1" 2>/dev/null || fail "refresh left the old lock running"
printf '%s' "$J" | "$S" stop
! kill -0 "$P2" 2>/dev/null && [ ! -e "$F" ] || fail "stop did not release"

# Agent dies -> lock dies with it, no Stop hook needed.
J="$J" fake_agent "'$S' start"; AG=$!; sleep 1; P3=$(cat "$F")
kill "$AG"; sleep 1.5
! kill -0 "$P3" 2>/dev/null || fail "lock outlived the agent"
[ -z "$("$S" status)" ] || fail "status did not clear the dead lock"

# Cursor sends conversation_id instead of session_id.
printf '%s' '{"conversation_id":"conv-9","hook_event_name":"beforeSubmitPrompt"}' | "$S" start cursor
"$S" status | grep -q "^cursor	conv-9	" || fail "cursor conversation_id not handled"
# agy sends camelCase conversationId.
printf '%s' '{"conversationId":"3baa5e76-2df5","hookEventName":"PreInvocation"}' | "$S" start agy
"$S" status | grep -q "^agy	3baa5e76-2df5	" || fail "agy conversationId not handled"
"$S" stop-all; [ -z "$("$S" status)" ] || fail "stop-all left locks"

# The session's folder name is the 5th status column: cwd, or Cursor's workspace_roots[0].
printf '%s' '{"session_id":"f1","cwd":"/Users/x/Code/api-server/"}' | "$S" start
printf '%s' '{"conversation_id":"f2","workspace_roots":["/Users/x/web"]}' | "$S" start cursor
"$S" status | grep -q "^claude	f1	.*	api-server$" || fail "cwd folder missing: $("$S" status)"
"$S" status | grep -q "^cursor	f2	.*	web$" || fail "cursor workspace_roots folder missing"
# A hostile cwd only ever yields a plain name, or nothing.
printf '%s' '{"session_id":"f3","cwd":"../../x"}' | "$S" start
printf '%s' '{"session_id":"f4","cwd":"/a/b\tc"}' | "$S" start
printf '{"session_id":"f5","cwd":"/%s"}' "$(head -c 1000000 /dev/zero | tr '\0' a)" | "$S" start
"$S" status | grep -q "^claude	f3	.*	x$" || fail "relative cwd not reduced to its last name"
[ "$("$S" status | awk -F'\t' '$2=="f4"{print NF}')" = 5 ] || fail "tab in cwd broke the status columns"
"$S" status | grep "^claude	f4	" | grep -q "	$" || fail "control character in cwd was stored"
! "$S" status | grep "^claude	f5	" | grep -q "aaaa" || fail "1 MB cwd was stored"
printf '%s' '{"session_id":"f1"}' | "$S" stop
[ ! -e "$NODOZE_DIR/claude.f1.dir" ] || fail "stop left the folder file"
"$S" stop-all; ls "$NODOZE_DIR" | grep -q '\.dir$' && fail "stop-all left folder files"

# Manual hold is bounded and validated.
"$S" hold 120; "$S" status | grep -q "^manual	manual	" || fail "hold did not take a lock"
"$S" hold 999999 2>/dev/null && fail "hold accepted an unbounded duration"
"$S" stop-all

# Hostile / malformed input does nothing.
printf '%s' '{"session_id":"../../escape"}' | "$S" start
printf 'not json' | "$S" start
printf '%s' "$J" | "$S" start 'Bad/Agent'
[ ! -e "$NODOZE_DIR/../../escape.pid" ] && ! ls "$NODOZE_DIR" | grep -q -e escape -e / || fail "bad id accepted"
[ -e "$NODOZE_DIR/agent.test-sess_1.pid" ] || fail "bad agent name not normalised"
"$S" stop-all

# A stale pid file pointing at an unrelated live process must not get it killed.
sleep 30 & V=$!; echo "$V" > "$F"
printf '%s' "$J" | "$S" stop
kill -0 "$V" 2>/dev/null || fail "killed a non-caffeinate process"; kill "$V"

# Lid-closed mode, against a fake pmset that records disablesleep and reports canned power state.
FK="$NODOZE_DIR/fake"; mkdir -p "$FK"; echo 0 > "$FK/ds"; echo "'AC Power'" > "$FK/batt"; : > "$FK/therm"
cat > "$FK/pmset" <<'EOF'
#!/bin/bash
d="$(dirname "$0")"
case "$*" in
  "-g batt") cat "$d/batt" ;;
  "-g therm") cat "$d/therm" ;;
  "-g") printf ' lowpowermode         %s\n' "$(cat "$d/lpm" 2>/dev/null || echo 0)"
        [ "$(cat "$d/ds")" = 1 ] && printf ' SleepDisabled\t\t1\n' ;;
  "-a disablesleep 0"|"-a disablesleep 1") echo "$3" > "$d/ds" ;;
esac
EOF
chmod +x "$FK/pmset"
export NODOZE_PMSET="$FK/pmset" NODOZE_SUDO="" NODOZE_LID_RULE="$FK/rule" NODOZE_LID_POLL=1
ds() { cat "$FK/ds"; }
printf '%s' "$J" | "$S" start; [ "$(ds)" = 0 ] || fail "lid mode acted without the sudoers rule"
"$S" stop-all
touch "$FK/rule"
printf '%s' "$J" | "$S" start; [ "$(ds)" = 1 ] || fail "lid mode did not disable sleep on AC"
G=$(cat "$NODOZE_DIR/lid-guard" 2>/dev/null); ps -o args= -p "${G:-0}" | grep -q lid-guard || fail "no lid guard running"
printf '%s' "$J" | "$S" stop; [ "$(ds)" = 0 ] || fail "stop did not re-enable sleep"
echo "-InternalBattery-0 (id=1)	15%; discharging;" > "$FK/batt"
printf '%s' "$J" | "$S" start; [ "$(ds)" = 0 ] || fail "lid mode ignored a 15% battery"
echo "-InternalBattery-0 (id=1)	60%; discharging;" > "$FK/batt"; echo 1 > "$FK/lpm"
"$S" lid-sync; [ "$(ds)" = 0 ] || fail "lid mode ignored Low Power Mode"
rm "$FK/lpm"; "$S" lid-sync; [ "$(ds)" = 1 ] || fail "lid mode off on a 60% battery"
echo "CPU_Speed_Limit 	= 70" > "$FK/therm"; "$S" lid-sync; [ "$(ds)" = 0 ] || fail "lid mode ignored a thermal limit"
: > "$FK/therm"; "$S" stop-all
# The guard re-enables sleep when the agent dies, with no stop hook.
J="$J" fake_agent "'$S' start"; AG=$!; sleep 1
[ "$(ds)" = 1 ] || fail "lid mode not on for the fake agent"
kill "$AG"; for _ in 1 2 3 4 5 6 7 8; do [ "$(ds)" = 0 ] && break; sleep 1; done
[ "$(ds)" = 0 ] || fail "guard left sleep disabled after the agent died"
rm "$FK/rule"

echo "PASS: all nodoze.sh checks"
