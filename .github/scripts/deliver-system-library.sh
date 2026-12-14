#!/bin/sh

# Delivery of an app whose gem loads a library from the Linux
# distribution on Debian and Ubuntu: test/fixtures/system_library,
# whose png_version gem links libpng16.so.16, on a computer that has never
# seen Ruby and has no libpng until apt brings it.
#
#   deliver-system-library.sh FOLDER LIBPNG...
#
# FOLDER holds "System Library-PLATFORM.tar.gz", ".AppImage", and ".deb".
# Each LIBPNG is the path, below the download cache
# (/cache/fledge/downloads), of a package file that runtime/sources.yml
# pins for this image, as .github/scripts/deb-packages.rb lists them: the
# package that provides libpng16.so.16. The check reaches no network, so
# apt takes it from these files. Before it installs anything, the
# archive's program and the AppImage, extracted as a computer without FUSE
# runs it, must say which library is missing and exit with 72, naming no
# gem; the .deb must depend on the package that provides libpng16.so.16,
# apt must refuse it without that package, and install it with the package
# files; and the installed program, and the archive's, must run and print
# the libpng the computer has.
#
# This is POSIX sh on purpose: nothing here may need Ruby.

set -eu

# The files are copied, since the AppImage has to be made executable and
# the folder is mounted read-only.
folder=$(mktemp -d)
cp "$1"/*.tar.gz "$1"/*.AppImage "$1"/*.deb "$folder"/
shift
[ "$#" -gt 0 ] || { echo "::error::Delivery (system library): no libpng package file was given" >&2; exit 1; }
cache=/cache/fledge/downloads
name="System Library"
package=com.setdef.fledge.systemlibrary
platform=$(dpkg --print-architecture)
case "$platform" in
  amd64) platform=x86_64-linux ;;
  arm64) platform=aarch64-linux ;;
esac

fail() {
  echo "::error::Delivery (system library): $*" >&2
  exit 1
}

# missing LABEL COMMAND...: COMMAND exits with 72 and names libpng16.so.16
# and nothing of Ruby's.
missing() {
  label=$1
  shift
  status=0
  out=$("$@" 2>&1) || status=$?
  echo "$label: $out"
  [ "$status" -eq 72 ] || fail "$label exited with $status, not 72"
  printf '%s' "$out" | grep -q "this app needs libpng16\.so\.16, which this computer does not have" || fail "$label did not name libpng16.so.16"
  if printf '%s' "$out" | grep -qi "ruby\|png_version\|LoadError"; then
    fail "$label named Ruby or a gem"
  fi
  echo "ok: $label names the missing library and exits with 72"
}

# runs LABEL COMMAND...: COMMAND prints the libpng it loaded and exits 0.
runs() {
  label=$1
  shift
  out=$("$@" 2>&1) || fail "$label failed: $out"
  printf '%s' "$out" | grep -q "^png_version loaded libpng 1\.6\.[0-9]* from the system$" || fail "$label printed: $out"
  echo "ok: $label: $out"
}

if ls /usr/lib/*/libpng16.so.16 >/dev/null 2>&1; then
  fail "this computer has libpng before the test begins"
fi

work=$(mktemp -d)
tar -xzf "$folder/$name-$platform.tar.gz" -C "$work"
archived="$work/$name-$platform/$name"
missing "the archive's program" env -i PATH=/usr/bin:/bin "$archived"

image="$folder/$name-$platform.AppImage"
chmod +x "$image"
(cd "$work" && missing "the AppImage" env -i PATH=/usr/bin:/bin APPIMAGE_EXTRACT_AND_RUN=1 "$image")

depends=$(dpkg-deb --field "$folder/$name-$platform.deb" Depends)
echo "Depends: $depends"
# glibc's version is the floor of the opt-in runtime that system_library
# builds on (its AppImage needs the opt-in), 2.28, or the newer one the
# gem's file, compiled on this runner, needs.
printf '%s' "$depends" | grep -Eq "^libc6 \(>= 2\.(2[89]|[3-9][0-9])\), libpng16-16t64 \(>= [^)]+\)$" || fail "the .deb depends on '$depends'"
echo "ok: the .deb depends on libc6 and libpng16-16t64"

# With no package index and no network, apt has nothing to satisfy the
# .deb's dependency from but the files it is given.
if DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$folder/$name-$platform.deb" >/dev/null 2>&1; then
  fail "apt installed the .deb without a package for libpng"
fi
echo "ok: apt refuses the .deb without a package for libpng"
count=$#
while [ "$count" -gt 0 ]; do
  file=$1
  shift
  echo "${file%%/*}  $cache/$file" | sha256sum --strict --quiet -c - || fail "$file is not the file its folder's SHA-256 names"
  set -- "$@" "$cache/$file"
  count=$((count - 1))
done
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$folder/$name-$platform.deb" "$@" >/dev/null || fail "apt could not install the .deb with the libpng files"
ls /usr/lib/*/libpng16.so.16 >/dev/null 2>&1 || fail "apt installed the .deb without libpng"
echo "ok: apt installed $package and libpng with it, from files"

runs "the installed program" env -i PATH=/usr/bin:/bin "/usr/lib/$package/$name"
runs "the archive's program, with libpng installed" env -i PATH=/usr/bin:/bin "$archived"

DEBIAN_FRONTEND=noninteractive apt-get remove -y -qq "$package" >/dev/null || fail "apt could not remove $package"
[ ! -e "/usr/lib/$package" ] || fail "/usr/lib/$package remains"
echo "ok: apt removed $package"
