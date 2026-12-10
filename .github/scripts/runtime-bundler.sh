#!/usr/bin/env bash

# Prints the version of the Bundler in PLATFORM's runtime from the release
# TAG, the one README.md's Installation tells a developer to install and run
# (gem install bundler -v VERSION, then bundle _VERSION_ install). A
# release's NOTICES file for a platform lists each gem its runtime holds,
# so the version comes from the release itself: Fledge is not installed
# yet when the workflow needs it, and the Bundler of the Ruby on a runner
# is whichever the Ruby came with. Needs GITHUB_REPOSITORY and GH_TOKEN, as gh does.
#
#   .github/scripts/runtime-bundler.sh v0.19.1 x86_64-linux   # 4.1.1
set -euo pipefail

tag=$1
platform=$2
notices="fledge-runtime-${tag#v}-$platform-NOTICES.txt"

# A Windows runtime's NOTICES file ends its lines with CR LF, which awk on macOS
# keeps. No early exit from awk: it would close the pipe on gh, which pipefail
# reports.
version=$(gh release download "$tag" --repo "$GITHUB_REPOSITORY" --pattern "$notices" --output - | tr -d '\r' |
  awk 'found && $1 == "Version:" { print $2; found = 0 } /^bundler \(default gem\)$/ { found = 1 }')
if [ -z "$version" ]; then
  echo "runtime-bundler.sh: $notices of $tag lists no Bundler" >&2
  exit 1
fi
echo "$version"
