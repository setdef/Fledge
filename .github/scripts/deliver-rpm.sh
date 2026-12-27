#!/bin/sh

# Delivery of the .rpms of a windowed app and of a console app on Fedora,
# Red Hat Enterprise Linux, and the systems built from them:
# test/fixtures/windowed_app's, and those of versions of
# test/fixtures/commands, installed with dnf as root on a computer that has
# never seen Ruby, run, upgraded, and removed.
#
#   deliver-rpm.sh WINDOWED.rpm OLDER.rpm NEWER.rpm MOVED.rpm OTHER.rpm
#
# NEWER lists the programs in another order than OLDER, MOVED has another
# publisher and the same identifier, and OTHER, of the highest version, has
# another publisher and no identifier.
#
# rpm must find every digest of each package right. dnf must install each
# from the file alone, with no network. The windowed app's files must be
# where desktops look. A shell must find each command of the console app and
# no other new one, and dnf must refuse the package while another program has
# one of its commands' names, or another package its name, saying whose.
# rpm --verify must
# find each file as the package has it, the programs must run as an ordinary
# user, and removing the packages must leave no file behind that was not
# there before.
#
# This is POSIX sh on purpose: nothing here may need Ruby.

set -eu

fail() {
  echo "::error::Delivery (.rpm): $*" >&2
  exit 1
}

# expect LABEL ACTUAL EXPECTED
expect() {
  [ "$2" = "$3" ] || fail "$1 is '$2', not '$3'"
  echo "ok: $1 is $3"
}

# absolute FILE
absolute() {
  echo "$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
}

windowed=$(absolute "$1")
older=$(absolute "$2")
newer=$(absolute "$3")
moved=$(absolute "$4")
other=$(absolute "$5")
[ "$(id -u)" -eq 0 ] || fail "this installs as root, in a container"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
chmod 755 "$work"

# Every file and link of the system, but for what changes on its own and
# rpm's own records.
files() {
  find / -xdev \( -path /proc -o -path /sys -o -path /dev -o -path /tmp -o -path /var -o -path /run -o -path /root -o -path /usr/lib/sysimage \) -prune -o -print | sort
}

# The names in the folders that a shell looks for a command in.
commands() {
  find /usr/local/sbin/ /usr/local/bin/ /usr/sbin/ /usr/bin/ /sbin/ /bin/ -mindepth 1 -maxdepth 1 -printf '%f\n' 2>/dev/null | sort -u
}

# dnf_says COMMAND...: runs dnf with no repository, and keeps what it says.
dnf_says() {
  dnf --disablerepo='*' -y "$@" >"$work/out" 2>&1
}

# runs PROGRAM...: runs it as an ordinary user, in an empty environment. The
# images of Fedora have no setpriv, and every one has chroot.
runs() {
  env -i PATH=/usr/bin:/bin HOME="$work" /usr/sbin/chroot --userspec=65534:65534 --groups=65534 / "$@"
}

# left PACKAGE: dnf removes PACKAGE, which leaves nothing.
left() {
  dnf_says remove "$1" || fail "dnf could not remove $1: $(cat "$work/out")"
  files | comm -13 "$work/files" - >"$work/left"
  [ ! -s "$work/left" ] || fail "removing $1 left these behind: $(cat "$work/left")"
  echo "ok: removing $1 left nothing of it behind"
}

for package in "$windowed" "$older" "$newer" "$moved" "$other"; do
  # rpm 6 exits with 1 for a package that nobody signed.
  rpmkeys --checksig --verbose "$package" >"$work/out" 2>&1 || true
  grep -q "Header SHA256 digest: OK" "$work/out" || fail "$package has no right digest of its header: $(cat "$work/out")"
  grep -q "Payload SHA256 digest: OK" "$work/out" || fail "$package has no right digest of its payload: $(cat "$work/out")"
  if grep -qE "BAD|MISMATCH" "$work/out"; then fail "$package has a wrong digest: $(cat "$work/out")"; fi
  echo "ok: rpm finds the digests of $package right"
done

files >"$work/files"
commands >"$work/commands"

identifier=com.setdef.fledge.HelloWindow
package=com.setdef.fledge.hellowindow
dnf_says install "$windowed" || fail "dnf could not install $windowed: $(cat "$work/out")"
expect "what rpm says of the package" "$(rpm -q --qf '%{name} %{version} %{vendor} %{url} %{summary}' "$package")" \
  "$package 1.2.3 setdef https://github.com/setdef/Fledge Says hello from a window"
rpm --verify "$package" || fail "rpm finds files of $package changed"
expect Exec "$(sed -n 's/^Exec=//p' "/usr/share/applications/$identifier.desktop")" "\"/usr/lib/$package/Hello Window\" %F"
for file in mime/packages/$identifier.xml icons/hicolor/256x256/apps/$identifier.png licenses/$package/LICENSE; do
  [ -f "/usr/share/$file" ] || fail "there is no /usr/share/$file"
done
expect "the license's file" "$(rpm -q --licensefiles "$package")" "/usr/share/licenses/$package/LICENSE"
mkdir -m 777 "$work/report"
status=0
runs "/usr/lib/$package/Hello Window" "$work/report/report.json" 4 || status=$?
expect "the program's status" "$status" 4
grep -q '"program":"main.rb"' "$work/report/report.json" || fail "the program reports $(cat "$work/report/report.json")"
left "$package"

# installed VERSION: the console app of VERSION is installed, and each of its
# commands runs, found by its name.
installed() {
  expect "the version dnf installed" "$(rpm -q --qf '%{version}' greeting-tools)" "$1"
  rpm --verify greeting-tools || fail "rpm finds files of greeting-tools changed"
  commands | comm -13 "$work/commands" - >"$work/added"
  expect "the commands on PATH" "$(tr '\n' ' ' <"$work/added")" "greet greet-server "
  for command in greet greet-server; do
    out=$(runs "$command") || fail "$command did not run"
    case "$out" in "$command on Ruby "*) echo "ok: $out" ;; *) fail "$command printed '$out'" ;; esac
  done
}

# refused PACKAGE WHY: dnf fails to install PACKAGE, saying WHY.
refused() {
  if dnf_says install "$1"; then fail "dnf installed $1 though $2"; fi
  grep -qF "greeting-tools: not installing: $2" "$work/out" || fail "dnf did not say '$2': $(cat "$work/out")"
  echo "ok: dnf refused: $2"
}

echo theirs >/usr/bin/greet-server
refused "$older" "/usr/bin/greet-server is there already, and is not this app's."
expect "the other program" "$(cat /usr/bin/greet-server)" theirs
rm /usr/bin/greet-server

dnf_says install "$older" || fail "dnf could not install $older: $(cat "$work/out")"
installed 1.0.0
dnf_says install "$newer" || fail "dnf could not upgrade to $newer: $(cat "$work/out")"
installed 1.1.0
dnf_says install "$moved" || fail "dnf could not upgrade to $moved: $(cat "$work/out")"
installed 1.2.0
refused "$other" "another package named greeting-tools is installed, published by setdef, Inc.,"
installed 1.2.0
left greeting-tools

echo "Delivered: Hello Window, and the commands greet and greet-server, as .rpms"
