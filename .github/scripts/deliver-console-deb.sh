#!/bin/sh

# Delivery of a console app's .deb on Debian and Ubuntu: the .debs of
# versions of test/fixtures/commands, installed with apt as root on a
# computer that has never seen Ruby, upgraded, run, and removed.
#
#   deliver-console-deb.sh OLDER.deb NEWER.deb MOVED.deb OTHER.deb
#
# NEWER lists the programs in another order than OLDER, MOVED has another
# publisher and the same identifier, and OTHER, of the highest version, has
# another publisher and no identifier.
#
# apt must refuse the older one while another program has one of its
# commands' names, or another package its name, where dpkg by itself
# would have replaced it; then install it from the file alone, with no
# network; apt show must tell what the app is, who publishes it, its
# license, and its homepage; a shell that looks on PATH must find each of the app's commands and
# no other new one, with the ruby, gem, and bundle that it found before;
# the commands must run as an ordinary user; apt must upgrade to NEWER and
# then to MOVED, and refuse OTHER, saying whose the installed package is;
# and removing the package by its name must leave no file
# behind that was not there before.
#
# This is POSIX sh on purpose: nothing here may need Ruby.

set -eu

older=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
newer=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
moved=$(cd "$(dirname "$3")" && pwd)/$(basename "$3")
other=$(cd "$(dirname "$4")" && pwd)/$(basename "$4")
package=greeting-tools

fail() {
  echo "::error::Delivery (console .deb): $*" >&2
  exit 1
}

# expect LABEL ACTUAL EXPECTED
expect() {
  [ "$2" = "$3" ] || fail "$1 is '$2', not '$3'"
  echo "ok: $1 is $3"
}

[ "$(id -u)" -eq 0 ] || fail "this installs as root, in a container"

# Every file and link of the system, but for what changes on its own and
# dpkg's own records.
files() {
  find / -xdev \( -path /proc -o -path /sys -o -path /dev -o -path /tmp -o -path /var -o -path /run \) -prune -o -print | sort
}

# The names in the folders that a shell looks for a command in.
commands() {
  find /usr/local/sbin /usr/local/bin /usr/sbin /usr/bin /sbin /bin -mindepth 1 -maxdepth 1 -printf '%f\n' 2>/dev/null | sort -u
}

# What a shell finds for ruby, gem, and bundle.
rubys() {
  for each in ruby gem bundle; do
    echo "$each: $(command -v "$each" || echo none)"
  done
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
chmod 755 "$work"
files >"$work/files"
commands >"$work/commands"
found=$(rubys)

expect Package "$(dpkg-deb --field "$older" Package)" "$package"

# run VERSION: apt installs or upgrades to the package of VERSION, and
# each command runs, found by its name, as an ordinary user.
run() {
  expect "the version apt installed" "$(dpkg-query -W -f '${Version}' "$package")" "$1"
  commands | comm -13 "$work/commands" - >"$work/added"
  expect "the commands on PATH" "$(tr '\n' ' ' <"$work/added")" "greet greet-server "
  expect "what a shell finds for Ruby" "$(rubys)" "$found"
  for command in greet greet-server; do
    out=$(cd / && env -i PATH=/usr/bin:/bin HOME="$work" setpriv --reuid=65534 --regid=65534 --clear-groups "$command") ||
      fail "$command did not run"
    case "$out" in "$command on Ruby "*) echo "ok: $out" ;; *) fail "$command printed '$out'" ;; esac
  done
}

# refused PACKAGE WHY: apt fails to install PACKAGE, saying WHY.
refused() {
  if DEBIAN_FRONTEND=noninteractive apt-get install -y "$1" >"$work/out" 2>&1; then
    fail "apt installed $1 though $2"
  fi
  grep -qF "$package: not installing: $2" "$work/out" || fail "apt did not say '$2': $(cat "$work/out")"
  echo "ok: apt refused: $2"
}

# A file that no package owns, as an alternative's link is, and one in
# /bin, which is /usr/bin where /usr is merged.
for taken in /usr/bin/greet /bin/greet-server /usr/games/greet; do
  mkdir -p "$(dirname "$taken")"
  echo theirs >"$taken"
  case "$taken" in /bin/*) said="/usr/bin/greet-server" ;; *) said=$taken ;; esac
  refused "$older" "$said is there already, and is not this app's."
  expect "$taken" "$(cat "$taken")" theirs
  rm "$taken"
done

# A package of the same name.
mkdir -p "$work/theirs/DEBIAN"
printf 'Package: %s\nVersion: 0.1\nArchitecture: all\nMaintainer: x\nDescription: x\n' "$package" >"$work/theirs/DEBIAN/control"
dpkg-deb --root-owner-group --build "$work/theirs" "$work/theirs.deb" >/dev/null
dpkg -i "$work/theirs.deb" >/dev/null
refused "$older" "another package named $package is installed, published by x,"
expect "the version of the other package" "$(dpkg-query -W -f '${Version}' "$package")" 0.1
apt-get remove -y -qq "$package" >/dev/null
rm -rf "$work/theirs" "$work/theirs.deb" "$work/out"

DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$older" >/dev/null || fail "apt could not install $older"
run 1.0.0
apt show "$package" >"$work/show" 2>/dev/null
for line in "Maintainer: setdef" "Homepage: https://github.com/setdef/Fledge" "License: MIT-0" "Description: Greets from two commands"; do
  grep -qxF "$line" "$work/show" || fail "apt show lacks '$line': $(cat "$work/show")"
  echo "ok: apt show says $line"
done
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$newer" >/dev/null || fail "apt could not upgrade to $newer"
run 1.1.0
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$moved" >/dev/null || fail "apt could not upgrade to $moved"
run 1.2.0
refused "$other" "another package named $package is installed, published by setdef, Inc.,"
run 1.2.0

DEBIAN_FRONTEND=noninteractive apt-get remove -y -qq "$package" >/dev/null || fail "apt could not remove $package"
files | comm -13 "$work/files" - >"$work/left"
[ ! -s "$work/left" ] || fail "removing the package left these behind: $(cat "$work/left")"
[ -z "$(dpkg --audit)" ] || fail "dpkg --audit has something to say: $(dpkg --audit)"
echo "ok: removing the package left nothing of it behind"

echo "Delivered: the commands greet and greet-server, as a .deb"
