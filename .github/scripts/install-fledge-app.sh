#!/usr/bin/env bash

# Installs the fledge app that release TAG publishes for PLATFORM, as
# docs/how-to/install-fledge.md has a developer do it: downloads the
# archive and SHA256SUMS, checks the one against the other, unpacks it into
# FOLDER, and checks that its fledge prints the release's version. Where
# GITHUB_PATH names a file, it puts the app's folder on the PATH of the
# job's later steps. Needs GITHUB_REPOSITORY and GH_TOKEN, as gh does.
#
#   .github/scripts/install-fledge-app.sh v0.31.0 x86_64-linux "$RUNNER_TEMP/fledge"
set -euo pipefail

tag=$1
platform=$2
folder=$3

case "$platform" in
  *-mingw-ucrt) archive="fledge-$platform.zip" ;;
  *) archive="fledge-$platform.tar.gz" ;;
esac

mkdir -p "$folder"
cd "$folder"
gh release download "$tag" --repo "$GITHUB_REPOSITORY" --pattern "$archive" --pattern SHA256SUMS --clobber

grep "  $archive\$" SHA256SUMS > checked || { echo "install-fledge-app.sh: SHA256SUMS of $tag lists no $archive" >&2; exit 1; }
# -c, since BusyBox's sha256sum, which Alpine has, takes no --check.
if command -v sha256sum > /dev/null; then
  sha256sum -c checked
else
  shasum -a 256 -c checked
fi

case "$archive" in
  *.zip) pwsh -NoProfile -Command "Expand-Archive -Path '$archive' -DestinationPath ." ;;
  *) tar -xzf "$archive" ;;
esac

app="$PWD/fledge-$platform"
program="$app/fledge"
[ -e "$program" ] || program="$app/fledge.exe"
version=$("$program" --version | tr -d '\r')
if [ "$version" != "fledge ${tag#v}" ]; then
  echo "install-fledge-app.sh: $archive of $tag printed '$version', not 'fledge ${tag#v}'" >&2
  exit 1
fi

if [ -n "${GITHUB_PATH:-}" ]; then
  if command -v cygpath > /dev/null; then cygpath -w "$app" >> "$GITHUB_PATH"; else echo "$app" >> "$GITHUB_PATH"; fi
fi
