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

echo "PASS: all nodoze.sh checks"
