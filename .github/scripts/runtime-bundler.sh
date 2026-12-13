#!/usr/bin/env bash

# Prints the version of the Bundler in PLATFORM's runtime from the release
# TAG, the one README.md's Installation tells a developer to install and run
# (gem install bundler -v VERSION, then bundle _VERSION_ install). It is the
# version in the file name of the default gem's specification
# (specifications/default/bundler-VERSION.gemspec) in the runtime's archive,
# which is what an app gets, whoever wrote the release's notices, and
# whichever project built the ruby. Fledge is not installed yet when the
# workflow needs it, and the Bundler of the Ruby on a runner is whichever
# the Ruby came with. Needs GITHUB_REPOSITORY and GH_TOKEN, as gh does.
#
#   .github/scripts/runtime-bundler.sh v0.19.1 x86_64-linux   # 4.1.1
set -euo pipefail

tag=$1
platform=$2
archive="fledge-runtime-${tag#v}-$platform.tar.gz"

# An iOS runtime holds a Ruby for each slice of its framework, so one version
# may be listed twice. tar reads the whole archive, so gh's pipe is never
# closed early, which pipefail would report.
versions=$(gh release download "$tag" --repo "$GITHUB_REPOSITORY" --pattern "$archive" --output - | tar -tzf - |
  sed -n 's|.*/specifications/default/bundler-\([0-9][^/]*\)\.gemspec$|\1|p' | sort -u)
if [ -z "$versions" ]; then
  echo "runtime-bundler.sh: $archive of $tag holds no specification of a default Bundler" >&2
  exit 1
fi
if [ "$(printf '%s\n' "$versions" | wc -l)" -ne 1 ]; then
  echo "runtime-bundler.sh: $archive of $tag holds default Bundlers of more than one version: $(printf '%s' "$versions" | tr '\n' ' ')" >&2
  exit 1
fi
echo "$versions"
