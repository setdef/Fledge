#!/usr/bin/env bash

# pin-watch.yml's one step, on a checkout of trunk with its history.
#
# It holds back each pin whose move was reverted on trunk
# (tasks/pin_hold.rb), in a commit of its own; asks every upstream for
# its newest release (tasks/pin_watch.rb), says what it found, and keeps
# it as tmp/pin-watch.json; and moves each pin that is behind in a commit
# of its own (tasks/pin_move.rb), once the move passes the checks that
# need no run of CI (tasks/pin_check.rb). Each commit then passes the
# gate a person's push passes, bin/check and bundle exec rake, as it is
# made, so that a move that fails it is left out alone.
#
# It pushes nothing. When trunk's tip is still the commit it made the
# moves on, it hands them on to pin-watch.yml's push job as
# tmp/pin-moves/moves.bundle, a git bundle, with that commit in
# tmp/pin-moves/base; the push job pushes them with the release App's
# token, which nothing on this runner may hold (issue 348). When trunk
# moved under the watch, it starts over on trunk's new tip, since the
# gate passed the moves on the commit they were made on.
#
# Last, it keeps two kinds of issue, so that a person sees the same day
# what only a job's log would say: one for each pin the moves hold back,
# titled "Pin held back: NAME VERSION", with the red run's failed log, and
# one for each move it refused, titled "Pin not moved: NAME VERSION", with
# why. It closes the issue of each hold that is gone, and of each move it
# no longer refuses. Each title starts with "Internal (OWNER/REPO): " and
# each issue has the label internal, since none is about what a user sees;
# an issue titled without that start is still the watch's.
#
# It exits 1, after doing all it can, when a person is needed: an
# upstream could not be read, a pin held for a person is overdue, a
# pin's line has ended, a pin could not be moved or failed its checks, a
# commit failed the gate, or trunk moved under every try.
#
# PIN_WATCH_PUSH=false hands nothing on. GH_TOKEN is the token gh uses,
# GITHUB_TOKEN the one GitHub's API is asked with for releases, and
# GITHUB_REPOSITORY the repository whose issues it keeps.
set -euo pipefail

: "${GITHUB_REPOSITORY:?}"
push=${PIN_WATCH_PUSH:-true}
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
server=${GITHUB_SERVER_URL:-https://github.com}
bot=(-c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com")
title="Pin held back:"
refused="Pin not moved:"
internal="Internal ($GITHUB_REPOSITORY): "
status=0

mkdir -p tmp
rm -rf tmp/pin-moves

# jq.exe writes CRLF, and a CR left on a name matches no file, tag, or
# heading. The script runs on Linux in the workflow, and on Windows in
# its test.
jq() {
  command jq "$@" | tr -d '\r'
}

say() {
  echo "$*" | tee -a "$summary"
}

# Shows a command's output, and puts it in the summary.
shown() {
  cat "$1"
  {
    echo '```'
    cat "$1"
    echo '```'
  } >>"$summary"
}

# What failed in the gate's output $1, so that it shows above the lines
# that follow it, which can be more than the end of the output holds:
# the line bin/check ends with when a step failed, and each failure or
# error Minitest reports, with its test's name and message, up to the
# blank line that ends it. Rake's own "rake aborted!" is listed the same
# way.
failures() {
  awk '
    /^Failed: / { print; next }
    /^ *[0-9]+\) (Failure|Error):$/ || /^rake aborted!$/ { block = 12 }
    block > 0 { if ($0 == "") { block = 0; print ""; next } print; block-- }
  ' "$1"
}

# Runs "$@" without the step's tokens, which no check needs, with the
# tools mise.toml pins now: a move of the Ruby there, or of a gem that
# Gemfile.lock locks, leaves the environment this job began with behind.
as_moved() {
  env -u GH_TOKEN -u GITHUB_TOKEN mise x -- "$@"
}

# Passes the commit just made, $1, through the gate a person's push
# passes (CONTRIBUTING.md): bin/check of that commit, then bundle exec
# rake, which may change no file. Or else says why not, takes the commit
# back, and returns 1.
gate() {
  if as_moved ruby bin/check HEAD~1 >tmp/pin-gate.txt 2>&1 &&
    as_moved bundle exec rake >>tmp/pin-gate.txt 2>&1 &&
    changed=$(git status --porcelain) && echo "$changed" >>tmp/pin-gate.txt && [ -z "$changed" ]; then
    say "$1 passed bin/check and bundle exec rake."
    return 0
  fi
  local kept="tmp/pin-gates-failed/${1// /-}.txt"
  mkdir -p tmp/pin-gates-failed
  cp tmp/pin-gate.txt "$kept"
  failures tmp/pin-gate.txt >tmp/pin-gate-end.txt
  echo "The end of the gate's output:" >>tmp/pin-gate-end.txt
  tail -n 80 tmp/pin-gate.txt >>tmp/pin-gate-end.txt
  shown tmp/pin-gate-end.txt
  echo "::error::$1 failed the gate before a push, or bundle exec rake changed a file; each failed test and the end of its output are above, and all of it is in the artifact pin-watch as $kept"
  git reset --quiet --hard HEAD~1
  git clean --quiet -fd
  return 1
}

# Keeps why the move of the pin $1 was refused, the file $2, for its
# issue.
refuse() {
  printf '%s\t%s\n' "$1" "$(jq -r --arg n "$1" '.[] | select(.name == $n) | .newer' tmp/pin-watch.json)" >>tmp/pin-refused.tsv
  cp "$2" "tmp/pin-refused/$1.txt"
}

# Moves the pin $1, checks the move, and commits it; or else says why
# not, puts the checkout back, and returns 1.
move() {
  rm -f tmp/pin-move-message.txt
  if ruby tasks/pin_move.rb tmp/pin-watch.json "$1" --message tmp/pin-move-message.txt >tmp/pin-move.txt 2>&1 &&
    env -u GH_TOKEN -u GITHUB_TOKEN BUNDLE_FROZEN=true mise run setup >>tmp/pin-move.txt 2>&1 &&
    as_moved bundle exec rake licensing >>tmp/pin-move.txt 2>&1 &&
    ruby tasks/pin_check.rb tmp/pin-watch.json "$1" >>tmp/pin-move.txt 2>&1; then
    shown tmp/pin-move.txt
    git add --all
    git "${bot[@]}" commit --quiet --file tmp/pin-move-message.txt
    gate "The move of $1" && return 0
    refuse "$1" tmp/pin-gate-end.txt
    return 1
  fi
  shown tmp/pin-move.txt
  echo "::error::$1 was not moved; tmp/pin-move.txt above says why"
  git reset --quiet --hard
  refuse "$1" tmp/pin-move.txt
  return 1
}

# Holds, watches, and moves, on the checkout as it is.
watch() {
  ruby tasks/pin_hold.rb >tmp/pin-holds.txt
  if [ -n "$(git status --porcelain runtime/upstreams.yml)" ]; then
    git add runtime/upstreams.yml
    git "${bot[@]}" commit --quiet --file - <<EOF
chore: hold back the pins whose moves were reverted

A move of each pin below was reverted on trunk, so the pin watch holds
it back from that release until its upstream releases a newer one:

$(sed 's/^/- /' tmp/pin-holds.txt)
EOF
    say "Holds: $(tr '\t\n' ' ;' <tmp/pin-holds.txt)"
    # A move without its hold could take a pin back to the release a
    # revert took it from.
    if ! gate "The hold"; then
      status=1
      return 0
    fi
  fi
  rm -f tmp/pin-watch.json tmp/pin-refused.tsv
  rm -rf tmp/pin-refused
  local watched=0 name
  ruby tasks/pin_watch.rb tmp/pin-watch.json >tmp/pin-watch.txt || watched=$?
  shown tmp/pin-watch.txt
  [ "$watched" -eq 0 ] || [ "$watched" -eq 3 ] || status=1
  [ -f tmp/pin-watch.json ] || return 0
  # The file says the moves were tried, even when it stays empty.
  mkdir -p tmp/pin-refused
  : >tmp/pin-refused.tsv
  for name in $(jq -r '.[] | select(.status == "newer") | .name' tmp/pin-watch.json); do
    move "$name" || status=1
  done
}

handed=false
for _ in 1 2 3; do
  git fetch --quiet origin trunk
  git reset --quiet --hard FETCH_HEAD
  base=$(git rev-parse HEAD)
  status=0
  watch
  if [ "$(git rev-parse HEAD)" = "$base" ]; then
    say "Nothing to push."
    handed=true
    break
  fi
  if [ "$push" != true ]; then
    say "Pushed nothing, as asked: $(git log --format=%s "$base..HEAD" | paste -sd ';' -)"
    break
  fi
  git fetch --quiet origin trunk
  if [ "$(git rev-parse FETCH_HEAD)" = "$base" ]; then
    mkdir -p tmp/pin-moves
    git bundle create --quiet tmp/pin-moves/moves.bundle "$base..HEAD"
    echo "$base" >tmp/pin-moves/base
    say "Handed on for the push to trunk: $(git log --format='%h %s' "$base..HEAD" | paste -sd ';' -)"
    handed=true
    break
  fi
done
if [ "$handed" != true ]; then
  [ "$push" != true ] && exit "$status"
  echo "::error::trunk moved under every try"
  exit 1
fi

# The issues titled with $1, open and closed, each title without its
# start.
issues() {
  gh issue list --repo "$GITHUB_REPOSITORY" --state all --limit 200 --search "in:title \"$1\"" --json number,title,state |
    jq --arg start "$internal" 'map(.title |= ltrimstr($start))'
}

# Opens an issue titled $1, for Fledge's contributors, with the body in
# tmp/pin-issue.md.
open_issue() {
  gh issue create --repo "$GITHUB_REPOSITORY" --title "$internal$1" --label internal --body-file tmp/pin-issue.md
}

# Closes each open issue of $1, titled with $2, whose pin and version no
# line of the file $3 names, saying the comment $4, in which PIN and
# VERSION stand for the issue's own.
close_gone() {
  local number heading named comment
  jq -r '.[] | select(.state == "OPEN") | [.number, .title] | @tsv' "$1" | while IFS=$'\t' read -r number heading; do
    [[ "$heading" == "$2 "* ]] || continue
    named=${heading#"$2 "}
    awk -F '\t' -v named="$named" '$1 " " $2 == named { found = 1 } END { exit !found }' "$3" && continue
    comment=${4//PIN/${named% *}}
    gh issue close "$number" --repo "$GITHUB_REPOSITORY" --comment "${comment//VERSION/${named##* }}"
  done
}

# One issue for each hold the moves leave, opened once; and every open
# one whose hold is gone, closed.
ruby tasks/pin_hold.rb list >tmp/pin-holds.txt
issues "$title" >tmp/pin-issues.json
while IFS=$'\t' read -r name version source; do
  heading="$title $name $version"
  jq -e --arg t "$heading" 'any(.[]; .title == $t)' tmp/pin-issues.json >/dev/null && continue
  {
    echo "The pin watch moved $name to $version, the move was reverted on trunk, and the watch holds the pin back from $version until $name releases a newer one (\`runtime/upstreams.yml\`, reverted)."
    echo
    case "$source" in
    "$server"/*/actions/runs/*)
      echo "The red run: $source"
      echo
      echo "The end of each failed step's log:"
      echo
      echo '```'
      gh run view "${source##*/}" --repo "$GITHUB_REPOSITORY" --log-failed 2>&1 | tail -n 150 | cut -c 1-300 || true
      echo '```'
      ;;
    *) echo "The revert names no red run: $server/$GITHUB_REPOSITORY/commit/$source" ;;
    esac
  } >tmp/pin-issue.md
  open_issue "$heading"
done <tmp/pin-holds.txt
close_gone tmp/pin-issues.json "$title" tmp/pin-holds.txt "The pin watch no longer holds back PIN from VERSION: the moves it hands on for trunk take the hold out of \`runtime/upstreams.yml\`."

# One issue for each move this run refused, opened unless one is open; and
# every open one whose move it did not refuse, closed, when it tried the
# moves at all.
if [ -f tmp/pin-refused.tsv ]; then
  issues "$refused" >tmp/pin-issues.json
  while IFS=$'\t' read -r name version; do
    heading="$refused $name $version"
    jq -e --arg t "$heading" 'any(.[]; .title == $t and .state == "OPEN")' tmp/pin-issues.json >/dev/null && continue
    {
      echo "The pin watch found $name $version and did not move the pin to it."
      echo
      [ -z "${GITHUB_RUN_ID:-}" ] || echo "The run: $server/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
      echo
      echo "Why, or the end of it:"
      echo
      echo '~~~~'
      tail -n 150 "tmp/pin-refused/$name.txt" | cut -c 1-300
      echo '~~~~'
    } >tmp/pin-issue.md
    open_issue "$heading"
  done <tmp/pin-refused.tsv
  close_gone tmp/pin-issues.json "$refused" tmp/pin-refused.tsv "A run of the pin watch no longer refuses the move of PIN to VERSION."
fi
exit "$status"
