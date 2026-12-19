#!/bin/sh

# Delivery of a windowed app's .deb on Debian and Ubuntu: the
# .deb fledge build wrote for test/fixtures/windowed_app, installed with apt as
# root on a computer that has never seen Ruby, run, and removed.
#
#   deliver-deb.sh DEB [TOOL...]
#
# DEB is "Hello Window-PLATFORM.deb". Each TOOL is the path, below the
# download cache (/cache/fledge/downloads), of a package file that
# runtime/sources.yml pins for this image, as .github/scripts/deb-packages.rb
# lists them: desktop-file-utils, shared-mime-info, and what they need
# that the image lacks. dpkg-deb must read the fields the
# build gave it, for this computer's architecture; apt must install the
# TOOLs and then the .deb from files alone, with no network, resolving
# the .deb's dependency on a new enough glibc from what the computer
# has; the desktop entry, the app's definition of its file type, and the
# icons must be where desktops look; with the TOOLs, desktop-file-validate
# must accept the desktop entry, dpkg's trigger must have
# update-desktop-database list the app for application/x-hellowindow,
# and shared-mime-info's trigger must teach the MIME database
# *.hellowindow as that type, and forget it once the package is removed;
# the program must run from /usr/lib/PACKAGE, as the desktop entry's
# Exec has it, as root and as an ordinary user, with a PATH that holds no
# Ruby and in a hostile Ruby environment, and write its report and exit
# with the status it is given; and removing the package must leave
# nothing of it behind.
#
# No automated check of Fledge's reaches the internet, and a fresh Debian
# or Ubuntu image lacks desktop-file-utils and shared-mime-info. Given
# no TOOLs, the check says so, and names what it did not check.
#
# This is POSIX sh on purpose: nothing here may need Ruby.

set -eu

checks=$(cd "$(dirname "$0")" && pwd)
deb=$1
shift
name="Hello Window"
identifier=com.setdef.fledge.HelloWindow
package=com.setdef.fledge.hellowindow
version=1.2.3

fail() {
  echo "::error::Delivery (.deb): $*" >&2
  exit 1
}

# expect LABEL ACTUAL EXPECTED
expect() {
  [ "$2" = "$3" ] || fail "$1 is '$2', not '$3'"
  echo "ok: $1 is $3"
}

[ "$(id -u)" -eq 0 ] || fail "this installs as root, in a container"
deb=$(cd "$(dirname "$deb")" && pwd)/$(basename "$deb")

expect Package "$(dpkg-deb --field "$deb" Package)" "$package"
expect Version "$(dpkg-deb --field "$deb" Version)" "$version"
expect Architecture "$(dpkg-deb --field "$deb" Architecture)" "$(dpkg --print-architecture)"
expect Depends "$(dpkg-deb --field "$deb" Depends)" "libc6 (>= 2.28)"
expect Homepage "$(dpkg-deb --field "$deb" Homepage)" "https://github.com/setdef/Fledge"
expect Description "$(dpkg-deb --field "$deb" Description)" "Says hello from a window
 Hello Window is the windowed app that tests Fledge, which ships a Ruby
 app to people who don't have Ruby.
 .
 It opens no window: given a path, it writes a report there."

# The tools the desktop entry and the MIME database are checked with:
# each file must be the one whose SHA-256 names its folder, and apt
# installs them all at once from the files, with no package index, so
# that it takes nothing but them.
tools=no
if [ "$#" -gt 0 ]; then
  cache=/cache/fledge/downloads
  count=$#
  while [ "$count" -gt 0 ]; do
    file=$1
    shift
    echo "${file%%/*}  $cache/$file" | sha256sum --strict --quiet -c - || fail "$file is not the file its folder's SHA-256 names"
    set -- "$@" "$cache/$file"
    count=$((count - 1))
  done
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends "$@" >/dev/null || fail "apt could not install the tools"
  command -v desktop-file-validate >/dev/null 2>&1 || fail "the tools hold no desktop-file-validate"
  command -v update-mime-database >/dev/null 2>&1 || fail "the tools hold no update-mime-database"
  tools=yes
  echo "ok: apt installed desktop-file-utils and shared-mime-info from files"
else
  echo "::warning::Delivery (.deb): this image has no desktop-file-utils and no shared-mime-info, and the check was given no files of them, so desktop-file-validate, mimeinfo.cache, and the MIME database were not checked" >&2
fi

# The database a desktop finds a file's MIME type in, by the file's name,
# which update-mime-database compiles from /usr/share/mime/packages:
# shared-mime-info's dpkg trigger runs it when a package adds a file
# there or removes one. Before the app is installed, no definition names
# the extension the app's own files have.
globs=/usr/share/mime/globs2
if [ "$tools" = yes ]; then
  [ -f "$globs" ] || fail "there is no $globs, which shared-mime-info compiles"
  if grep -qF ':*.hellowindow' "$globs"; then
    fail "$globs names *.hellowindow before the package is installed"
  fi
  echo "ok: before the package, the MIME database knows no *.hellowindow file"
fi

if dpkg -s "$package" >/dev/null 2>&1; then
  fail "$package is installed before the test begins"
fi
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$deb" >/dev/null || fail "apt could not install $deb"
dpkg -s "$package" | grep -qx "Status: install ok installed" || fail "dpkg does not say $package is installed"
echo "ok: apt installed $package"

lib="/usr/lib/$package"
program="$lib/$name"
desktop="/usr/share/applications/$identifier.desktop"
[ -x "$program" ] || fail "$program is not executable"
expect "the program's owner" "$(stat -c %U:%G "$program")" root:root
grep -q "^This app was built with Fledge" "$lib/notices/NOTICES.txt" || fail "the app has no notices"
# The Ruby the app was built on, which it must report.
ruby=$("$checks/app-ruby.sh" "$lib")
[ -f "$desktop" ] || fail "there is no $desktop"
[ ! -e "$lib/$identifier.desktop" ] || fail "the desktop entry is in the app's folder as well"
if [ "$tools" = yes ]; then
  desktop-file-validate "$desktop" || fail "desktop-file-validate rejects $desktop"
  echo "ok: desktop-file-validate accepts the desktop entry"
  # dpkg's trigger runs update-desktop-database, which reads the MIME
  # types of every desktop entry into the cache desktops look a file's
  # apps up in.
  grep -q "^application/x-hellowindow=.*$identifier.desktop" /usr/share/applications/mimeinfo.cache || fail "mimeinfo.cache does not name $identifier.desktop for application/x-hellowindow"
  echo "ok: update-desktop-database lists the app for application/x-hellowindow"
fi
expect Name "$(sed -n 's/^Name=//p' "$desktop")" "$name"
expect Comment "$(sed -n 's/^Comment=//p' "$desktop")" "Says hello from a window"
expect Exec "$(sed -n 's/^Exec=//p' "$desktop")" "\"$program\" %F"
expect MimeType "$(sed -n 's/^MimeType=//p' "$desktop")" "inode/directory;application/x-hellowindow;"
mime="/usr/share/mime/packages/$identifier.xml"
[ -f "$mime" ] || fail "there is no $mime, the app's definition of its file type"
grep -qF '<glob pattern="*.hellowindow"/>' "$mime" || fail "$mime does not give *.hellowindow its type"
echo "ok: $mime defines *.hellowindow"
if [ "$tools" = yes ]; then
  grep -qx '[0-9]*:application/x-hellowindow:\*\.hellowindow' "$globs" || fail "$globs does not give *.hellowindow the type application/x-hellowindow"
  grep -qF '<comment>Hello Window report</comment>' /usr/share/mime/application/x-hellowindow.xml ||
    fail "the MIME database does not call application/x-hellowindow Hello Window report"
  echo "ok: the MIME database knows a *.hellowindow file as application/x-hellowindow, a Hello Window report"
fi
expect Icon "$(sed -n 's/^Icon=//p' "$desktop")" "$identifier"
expect Terminal "$(sed -n 's/^Terminal=//p' "$desktop")" false
doc="/usr/share/doc/$package"
# Debian Policy 12.5: the license, uncompressed, as the installed copyright
# file. Debian's and Ubuntu's container images install no other file of
# /usr/share/doc (their dpkg.cfg.d excludes it), so the changelog is read
# from the package: changelog.gz (12.7), from gzip -n -9, with no name or
# time in its header.
grep -qx "MIT No Attribution" "$doc/copyright" || fail "$doc/copyright is not the app's license: $(head -n 3 "$doc/copyright")"
grep -q "^Copyright © 2026 setdef\$" "$doc/copyright" || fail "$doc/copyright lost its copyright line"
expect "the copyright file's mode" "$(stat -c %a "$doc/copyright")" 644
unpacked=$(mktemp -d)
dpkg-deb --extract "$deb" "$unpacked"
changelog="$unpacked$doc/changelog.gz"
zcat "$changelog" | grep -qx "Hello Window 1.2.3" || fail "the package's changelog.gz is not the app's changelog"
expect "changelog.gz's gzip header" "$(od -An -tx1 -N10 "$changelog" | sed 's/^ *//')" "1f 8b 08 00 00 00 00 00 02 03"
expect "changelog.gz's mode" "$(stat -c %a "$changelog")" 644
rm -rf "$unpacked"
png="89 50 4e 47 0d 0a 1a 0a"
icons=""
for size in 16 32 64 128 256 512; do
  icon="/usr/share/icons/hicolor/${size}x$size/apps/$identifier.png"
  expect "the ${size}-pixel icon's first bytes" "$(od -An -tx1 -N8 "$icon" | sed 's/^ *//')" "$png"
  icons="$icons $icon"
done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
chmod 777 "$work"
empty="$work/empty-path"
mkdir -p "$empty"
if env -i PATH="$empty" /bin/sh -c 'command -v ruby' >/dev/null 2>&1; then
  fail "ruby is still reachable on the app's PATH"
fi
evil="$work/evil"
mkdir -p "$evil/lib"
echo 'raise "Delivery: the user'"'"'s Ruby environment leaked into the app"' >"$evil/json.rb"
echo "not a library" >"$evil/lib/libcrypt.so.2"
chmod -R a+rX "$evil"

# run LABEL [VAR=VALUE...]: runs the installed program from / as root in an
# empty environment plus VAR=VALUE..., and as nobody when LABEL begins
# with "nobody"; it must exit with 4, print nothing on standard error, and
# report this runtime's Ruby.
run() {
  label=$1
  shift
  report="$work/report-$$.json"
  rm -f "$report"
  # env takes the program to run after the last VAR=VALUE, so setpriv,
  # and the program after it, follow the caller's variables.
  case "$label" in nobody*) set -- "$@" "$setpriv" --reuid=65534 --regid=65534 --clear-groups ;; esac
  set +e
  (cd / && env -i PATH="$empty" HOME="$work" TMPDIR="$work" "$@" "$program" "$report" 4) >"$work/out" 2>"$work/err"
  status=$?
  set -e
  [ "$status" -eq 4 ] || { cat "$work/out" "$work/err"; fail "$label: exit status $status, not 4"; }
  [ ! -s "$work/err" ] || { cat "$work/err"; fail "$label: it wrote to standard error"; }
  grep -qF "\"ruby\":\"$ruby\"" "$report" || fail "$label: the report says another Ruby than $ruby: $(cat "$report")"
  grep -q '"program":"main.rb","folder":"app"' "$report" || fail "$label: the report says another program: $(cat "$report")"
  echo "ok: $label ran and reported $(cat "$report")"
}

setpriv=$(command -v setpriv) || fail "this computer has no setpriv (util-linux), to run the app as an ordinary user"
run "root"
run "nobody, an ordinary user"
run "a hostile Ruby environment" RUBYLIB="$evil" RUBYOPT="-rjson" GEM_HOME="$evil" GEM_PATH="$evil" \
  BUNDLE_GEMFILE="$evil/Gemfile" LD_LIBRARY_PATH="$evil/lib"

DEBIAN_FRONTEND=noninteractive apt-get remove -y -qq "$package" >/dev/null || fail "apt could not remove $package"
if dpkg -s "$package" 2>/dev/null | grep -qx "Status: install ok installed"; then
  fail "dpkg still says $package is installed"
fi
for left in "$lib" "$desktop" "$doc" "$mime" $icons; do
  [ ! -e "$left" ] || fail "removing the package left $left behind"
done
if [ "$tools" = yes ]; then
  [ ! -e /usr/share/mime/application/x-hellowindow.xml ] || fail "removing the package left the MIME database's x-hellowindow.xml behind"
  if grep -qF ':*.hellowindow' "$globs"; then
    fail "$globs still names *.hellowindow once the package is removed"
  fi
fi
[ -z "$(dpkg --audit)" ] || fail "dpkg --audit has something to say: $(dpkg --audit)"
echo "ok: removing the package left nothing of it behind"

echo "Delivered: $name, as a .deb"
