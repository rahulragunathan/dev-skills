#!/usr/bin/env bash
# One status line per review invocation of a pass, for the progress update the
# orchestrating agent posts every five minutes while reviewers run.
#
# Usage: progress.sh <scratch-dir> <pass>
#
# An invocation is a `<reviewer>_<mode>_p<pass>_c<chunk>_…txt` output file
# (prompt files are not), a Codex run's `.log`, a Gemini answer still streaming
# into `.part`, or one set aside as `.partial`.
#
# Both loops write `.state` (how the attempt ended) beside each output, and it is
# the only proof an attempt finished: an output is done only when its state is
# done. One with no state is still running, whatever it holds: Codex writes its
# answer before the loop has checked it. A running line gives how long since the
# attempt started and when its .log last changed; past the 25-minute print
# timeout it says to check the run. Both loops also write `.start` (the attempt's
# epoch), which dates a run where it exists, since a log can change at any time.
# An unfinished attempt with a later attempt of the same chunk is reported as
# superseded, not running.
set -u
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;; esac
dir="$1"; pass="$2"
now="$(date +%s)"
# mtime <file>: its modification time in epoch seconds. GNU stat -c first, checked to be a
# number, since GNU stat -f also succeeds and prints file system details instead.
mtime() {
  local t; t="$(stat -c %Y "$1" 2>/dev/null)"
  case "$t" in ''|*[!0-9]*) t="$(stat -f %m "$1" 2>/dev/null)" ;; esac
  case "$t" in ''|*[!0-9]*) t="$now" ;; esac   # unreadable: report it as just written
  echo "$t"
}
mins() { echo $(( (now - $(mtime "$1")) / 60 )); }
# started <base> <fallback file>: minutes since the attempt began.
started() {
  local s=""; [ -r "$1.start" ] && IFS= read -r s < "$1.start"
  case "$s" in ''|*[!0-9]*) mins "$2" ;; *) echo $(( (now - s) / 60 )) ;; esac
}
# superseded <name>: a later attempt of the same reviewer, pass and chunk exists.
superseded() {
  local stem att f other
  stem="${1%%_a[0-9]*}"
  att="$(printf '%s' "$1" | sed -E 's/.*_c[0-9]+_a([0-9]+)_.*/\1/')"
  case "$att" in ''|*[!0-9]*) return 1 ;; esac
  for f in "$dir/${stem}"_a*; do
    [ -e "$f" ] || continue
    other="$(basename "$f" | sed -E 's/.*_c[0-9]+_a([0-9]+)_.*/\1/')"
    case "$other" in ''|*[!0-9]*) continue ;; esac
    [ "$other" -gt "$att" ] && return 0
  done
  return 1
}
# say_superseded: the line for an attempt a later one replaced.
say_superseded() { echo "$reviewer $chunk $att: superseded by a later attempt"; }
# rung_answered: another rung of the same attempt left a non-empty answer, so this
# rung's `unavailable` is old news.
rung_answered() {
  local f s
  for f in "$dir/${reviewer}"_*_p"$pass"_"$chunk"_"$att"_*.txt; do
    s=""; [ -r "${f%.txt}.state" ] && IFS= read -r s < "${f%.txt}.state"
    [ -s "$f" ] && [ "$s" = done ] && return 0
  done
  return 1
}
# say_running: $line, flagged once $ran passes the 25-minute print timeout.
say_running() {
  if [ "$ran" -gt 25 ]; then echo "$line — past its timeout; check it"; else echo "$line"; fi
}
found=0
for out in "$dir"/*_p"$pass"_c*.txt "$dir"/*_p"$pass"_c*.part "$dir"/*_p"$pass"_c*.partial "$dir"/*_p"$pass"_c*.state \
           "$dir"/*_p"$pass"_c*.log; do
  [ -e "$out" ] || continue
  name="$(basename "$out")"
  case "$name" in *_prompt_*) continue ;; esac
  found=1
  reviewer="${name%%_*}"
  chunk="$(printf '%s' "$name" | sed -E 's/.*_p[0-9]+_(c[0-9]+)_.*/\1/')"
  att="$(printf '%s' "$name" | sed -E 's/.*_c[0-9]+_(a[0-9]+)_.*/\1/')"
  bytes="$(wc -c < "$out" | tr -d ' ')"
  state=""; [ -r "${out%.*}.state" ] && IFS= read -r state < "${out%.*}.state"
  case "$name" in
    *.log)
      # Only a run that has written nothing but its log yet: the running Codex attempt.
      base="${out%.log}"
      [ -e "$base.txt" ] || [ -e "$base.state" ] && continue
      if superseded "$name"; then say_superseded; continue; fi
      ran="$(started "$base" "$out")"
      line="$reviewer $chunk: running ${ran}m, log written $(mins "$out")m ago"
      say_running; continue ;;
    *.state)
      # Only an attempt that left nothing else, such as an unavailable rung, is reported from here.
      base="${out%.state}"
      [ -e "$base.txt" ] || [ -e "$base.part" ] || [ -e "$base.partial" ] && continue
      if superseded "$name"; then say_superseded; continue; fi
      [ "$state" = unavailable ] && rung_answered && continue
      echo "$reviewer $chunk: ${state:-unknown}"; continue ;;
    *.partial)
      if superseded "$name"; then
        say_superseded
        continue
      fi
      case "$state" in
        failed) echo "$reviewer $chunk: failed — $bytes bytes set aside" ;;
        cut-off) echo "$reviewer $chunk: failed — answer cut off, $bytes bytes set aside" ;;
        *) echo "$reviewer $chunk: failed — $bytes bytes set aside, reason not recorded" ;;
      esac
      continue ;;
    *.part) if superseded "$name"; then
              say_superseded
              continue
            fi
            # A final state is authoritative: the run stopped before moving its answer aside.
            case "$state" in failed|cut-off|unavailable)
              echo "$reviewer $chunk: $state — $bytes bytes left in .part"; continue ;;
            esac
            err="${out%.part}.err"
            ran="$(started "${out%.part}" "$([ -e "$err" ] && echo "$err" || echo "$out")")"
            line="$reviewer $chunk: running ${ran}m, last write $(mins "$out")m ago, $bytes bytes so far"
            say_running; continue ;;
  esac
  # A failed or unavailable state outranks any output the run left behind.
  case "$state" in failed|unavailable)
    if superseded "$name"; then say_superseded; continue; fi
    [ "$state" = unavailable ] && rung_answered && continue
    if [ -s "$out" ]; then echo "$reviewer $chunk: $state — $bytes bytes, not an answer"
    else echo "$reviewer $chunk: $state — no answer"; fi
    continue ;;
  esac
  if [ "$state" = done ]; then
    echo "$reviewer $chunk: done, $bytes bytes"
    continue
  fi
  if superseded "$name"; then
    say_superseded
    continue
  fi
  ran="$(started "${out%.txt}" "$out")"
  line="$reviewer $chunk: running ${ran}m"
  log="${out%.txt}.log"
  [ -e "$log" ] && line="$line, log written $(mins "$log")m ago"
  [ "$bytes" -gt 0 ] && line="$line, $bytes bytes, no end state yet"
  say_running
done
[ "$found" = 1 ] || echo "no invocations for pass $pass in $dir"
