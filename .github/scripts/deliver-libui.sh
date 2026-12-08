#!/bin/sh

# The LibUI probe, built for Windows: unpacks what fledge build wrote for
# test/fixtures/libui, starts its program from / with System32 alone on
# its PATH, and reads the report it writes once its window has been shown
# for a second: the window must have been visible, with its title, and
# LibUI must have opened its own gem's library.
#
#   deliver-libui.sh ARCHIVE LIBRARY
#
# ARCHIVE is "LibUIProbe-PLATFORM.zip"; LIBRARY is the file of libui-ng's
# library LibUI opens there, such as libui.x64.dll. The app must carry the
# three DLLs of Microsoft's Visual C++ runtime that its fledge.kdl asks
# for, in ruby\bin\ruby_builtin_dlls; it runs with System32 alone on its
# PATH, since Windows needs some of its environment to start a program. A
# run that has not ended after 90 seconds fails.
#
# This is POSIX sh on purpose: nothing here may need Ruby.

set -eu

archive=$1
library=$2

fail() {
  echo "::error::Delivery (LibUI): $*" >&2
  exit 1
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# native PATH: the path as the app's own program reads it.
native() {
  cygpath -w "$1"
}

# limit COMMAND...: runs COMMAND, ends it after 90 seconds, and returns
# its status.
limit() {
  "$@" &
  pid=$!
  (sleep 90 && kill "$pid" 2>/dev/null) &
  watcher=$!
  status=0
  wait "$pid" || status=$?
  kill "$watcher" 2>/dev/null || true
  wait "$watcher" 2>/dev/null || true
  return "$status"
}

# check REPORT LABEL
check() {
  [ -s "$1" ] || fail "$2 wrote no report"
  for fact in '"ruby":"4.1.0"' "\"library\":\"$library\"" '"title":"Hello LibUI"' '"visible":true'; do
    grep -q "$fact" "$1" || fail "$2's report lacks $fact: $(cat "$1")"
  done
  echo "ok: $2 showed its window and reported $(cat "$1")"
}

place="$work/My Apps"
mkdir -p "$place"
# Windows' own tar, which is libarchive's and reads a .zip.
"$(cygpath -u "$SYSTEMROOT")/System32/tar.exe" -xf "$(native "$archive")" -C "$(native "$place")"

program=$(find "$place" -maxdepth 2 -name 'LibUIProbe.exe' | head -n 1)
[ -n "$program" ] && [ -f "$program" ] || fail "no program of LibUIProbe in $(basename "$archive")"
found=$(find "$place" -name "$library" | head -n 1)
[ -n "$found" ] || fail "the app holds no $library"
echo "ok: the app holds ${found#"$place/"}"

builtin=$(dirname "$program")/ruby/bin/ruby_builtin_dlls
for dll in vcruntime140.dll vcruntime140_1.dll msvcp140.dll; do
  [ -n "$(find "$builtin" -maxdepth 1 -iname "$dll")" ] || fail "the app does not carry $dll in ruby/bin/ruby_builtin_dlls"
  echo "ok: the app carries $dll"
done
(cd / && limit env PATH="$(cygpath -u "$SYSTEMROOT")/System32" "$program" "$(native "$work/program.json")") ||
  fail "its program exited with $?"
check "$work/program.json" "its own program"
