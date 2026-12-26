#!/bin/sh

# Runs one check of a step that runs several, and when it fails, says which
# it was in an annotation, which GitHub shows on the run's page, where the
# step's name alone covers them all:
#
#   named-check.sh NAME COMMAND [ARGUMENT...]
#
# NAME is the check as a person knows it, such as "ruby/spec in Alpine", with
# no comma or colon, which end an annotation's title. The annotation's text is
# the last line of the command's output by which rake or one of its tasks says
# what failed ("Tasks: TOP => default => lint:shell", or one that starts with
# a cross), or else the command's exit status. It exits with that status.

set -eu

name=${1:?usage: named-check.sh NAME COMMAND [ARGUMENT...]}
shift
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# A pipe's status is its last command's, so the check's goes through a file.
{
  status=0
  "$@" 2>&1 || status=$?
  echo "$status" > "$work/status"
} | tee "$work/output"
status=$(cat "$work/status")
[ "$status" -ne 0 ] || exit 0

why=$(grep -E '^(Tasks: TOP|❌)' "$work/output" | tail -n 1 | sed 's/%/%25/g')
[ -n "$why" ] || why="$1 ended with status $status; the step's log has what it printed."
echo "::error title=$name failed::$why"
exit "$status"
