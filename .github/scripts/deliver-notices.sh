#!/bin/sh

# Checks a Linux app against what its own runtime says it contains: the
# code under the LGPL that the runtime's software bill of materials
# lists, and the source the bill lists for them. Nothing here names a
# library, a platform, or a release, so a runtime that gains or loses one
# needs no change to this script.
#
#   deliver-notices.sh APP_FOLDER PROGRAM
#
# APP_FOLDER is the unpacked app, and PROGRAM its launcher. The app holds
# one bill from Fledge, notices/sbom.spdx.json, and when its runtime's
# ruby is Outfit's, Outfit's, notices/outfit/sbom.spdx.json, with the
# NOTICES.txt beside each. For each, this script requires that:
#
#   - every source folder the bill lists is in the app, with the archive
#     that its BUILD.txt names, and its NOTICES.txt names the folder;
#   - every component under the LGPL with no exception (glibc's start
#     files have one for linking) has a source folder in its bill, the one
#     of the same download, and its NOTICES.txt says where the release
#     publishes the source;
#   - every file such a component ships as a library is in the app, and
#     its NOTICES.txt says the file may be replaced;
#   - each program that loads such a library at its start, as ldd shows,
#     loads the app's own copy, and some program loads it.
#
# A bill's comments say what each package ships as ("Ships as: lib/NAME,
# ..."), and the folder an Outfit ruby keeps its sources in is notices/,
# which the app keeps in notices/outfit/ (LicenseAudit::OutfitRuby.app_path).
#
# This is POSIX sh on purpose: nothing here may need Ruby. LDD names the
# program that lists a program's libraries, ldd by default.

set -eu

root=$1
program=$2
ldd=${LDD:-ldd}

fail() {
  echo "::error::Delivery: $*" >&2
  exit 1
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
tab=$(printf '\t')

# packages BILL: one line for each package of an SPDX bill, written as
# the license audit writes it (its keys on lines of their own, the license
# after the download and a comment after the license): ID, the download,
# the license, and the comment, apart by tabs.
packages() {
  awk '
    function value(line) { sub(/^[^:]*: "/, "", line); sub(/",?$/, "", line); return line }
    /^    \{/ { id = ""; license = ""; download = "NONE" }
    /^      "SPDXID": "SPDXRef-Package-/ { id = value($0); sub(/^SPDXRef-Package-/, "", id) }
    /^      "downloadLocation": / { download = value($0) }
    /^      "licenseConcluded": / { license = value($0) }
    /^      "comment": / && id != "" { print id "\t" download "\t" license "\t" value($0); id = "" }
  ' "$1"
}

# check_bill BILL NOTICES FOLDER: checks the app against one bill, whose
# notices are in NOTICES, and whose sources an app keeps in FOLDER. Appends
# the files of the libraries it lists to $work/libraries.
check_bill() {
  bill=$1
  notices=$2
  sources=$3
  [ -s "$bill" ] || fail "the app has no ${bill#"$root"/}"
  [ -s "$notices" ] || fail "the app has no ${notices#"$root"/}"
  packages "$bill" >"$work/packages"
  [ -s "$work/packages" ] || fail "${bill#"$root"/} lists no package with a comment: it is not the bill the license audit writes"
  cp "$work/packages" "$work/listed"

  lgpl=0
  while IFS=$tab read -r id download license comment; do
    case "$id" in *-source) continue ;; esac
    case "$license" in *"LGPL"*" WITH "*) continue ;; *LGPL*) ;; *) continue ;; esac
    lgpl=1
    awk -F "$tab" -v download="$download" '$1 ~ /-source$/ && $2 == download { found = 1 } END { exit !found }' "$work/listed" ||
      fail "${bill#"$root"/} lists $id under $license, and no package for its source, from $download"
    file=$(printf '%s\n' "$comment" | sed -n 's/^Ships as: \(lib\/[^ ,]*\),.*/\1/p')
    [ -n "$file" ] || continue
    [ -e "$root/$file" ] || fail "the app has no $file, which ${bill#"$root"/} lists as $id's file"
    grep -qx "  $file" "$notices" || fail "${notices#"$root"/} does not say $file is replaceable"
    echo "$file" >>"$work/libraries"
    echo "ok: the app holds $file, which ${bill#"$root"/} lists for $id"
  done <"$work/packages"
  if [ "$lgpl" = 1 ]; then
    grep -q '[.-]sources\.tar\.gz$' "$notices" || fail "${notices#"$root"/} does not say where the source of its LGPL libraries is published"
  fi

  while IFS=$tab read -r id _ _ comment; do
    case "$id" in *-source) ;; *) continue ;; esac
    listed=$(printf '%s\n' "$comment" | sed -n 's/^Ships as: \(notices\/sources\/[^\/ ,]*\)\/.*/\1/p')
    [ -n "$listed" ] || fail "${bill#"$root"/} lists $id with no folder of source: $comment"
    folder=$sources/${listed#notices/sources/}
    [ -s "$root/$folder/BUILD.txt" ] || fail "the app has no $folder/BUILD.txt"
    grep -qx "  $listed/" "$notices" || fail "${notices#"$root"/} does not say the app holds $listed/"
    found=
    for file in "$root/$folder"/*; do
      [ -f "$file" ] && [ "$(basename "$file")" != BUILD.txt ] || continue
      sum=$(sha256sum "$file" | cut -d ' ' -f 1)
      if grep -q "$sum" "$root/$folder/BUILD.txt"; then found=$file; fi
    done
    [ -n "$found" ] || fail "$folder/ holds no archive whose SHA-256 its BUILD.txt names"
    echo "ok: the app holds $listed/'s source, $(basename "$found"), as ${bill#"$root"/} lists"
  done <"$work/packages"
}

: >"$work/libraries"
check_bill "$root/notices/sbom.spdx.json" "$root/notices/NOTICES.txt" notices/sources
if grep -q '"externalDocumentRefs"' "$root/notices/sbom.spdx.json"; then
  check_bill "$root/notices/outfit/sbom.spdx.json" "$root/notices/outfit/NOTICES.txt" notices/outfit/sources
fi

# Each program the app starts loads a library from the app's lib/, never
# another copy: the one a person may replace is the one the app uses. A
# program that opens libruby when it starts, as the launcher does, loads
# what libruby needs through it, so libruby is read too.
lib=$(cd "$root/lib" && pwd -P)
sort -u "$work/libraries" >"$work/unique"
while read -r library; do
  soname=$(basename "$library")
  pattern=$(printf '%s' "$soname" | sed 's/\./\\./g')
  loaders=0
  for loader in "$program" "$root/bin/ruby" "$root"/lib/libruby.so*; do
    [ -f "$loader" ] || continue
    loaded=$("$ldd" "$loader" 2>/dev/null </dev/null | sed -n "s/^[[:space:]]*$pattern => \(.*\) (0x[0-9a-f]*)\$/\1/p")
    [ -n "$loaded" ] || continue
    loaders=$((loaders + 1))
    folder=$( (cd "$(dirname "$loaded")" 2>/dev/null && pwd -P) || echo none)
    case "$folder/$(basename "$loaded")" in
      "$lib/$soname"*) ;;
      *) fail "$loader resolves $soname to '$loaded', not the app's $library" ;;
    esac
    echo "ok: $(basename "$loader") loads $soname from the app ($loaded)"
  done
  [ "$loaders" -gt 0 ] || fail "no program of the app loads $soname, which its bill lists as a library the app loads when it starts"
done <"$work/unique"
