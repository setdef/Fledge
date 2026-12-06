#!/bin/sh

# Builds into dist/ the builder app that Delivery runs fledge build
# --from inside (deliver-from.sh, deliver-from.ps1): packs this checkout
# as the fledge gem, unpacks it into WORK/fledge as a framework would
# vendor it, copies the builder project beside it, whose fledge.kdl sets
# build_tools, has Bundler lock it for PLATFORM, and builds it with the
# runtime in FLEDGE_RUNTIME_DIR.
#
#   .github/scripts/prepare-from.sh WORK PLATFORM
set -eu
work=$1
platform=$2
root=$(pwd)
rm -rf "$work"
mkdir -p "$work"
gem build fledge.gemspec -o "$work/fledge.gem"
gem unpack "$work/fledge.gem" --target "$work"
gem spec "$work/fledge.gem" --ruby > "$work/fledge/fledge.gemspec"
cp -R test/fixtures/from/builder "$work/builder"
cd "$work/builder"
# The workflow's BUNDLE_FROZEN is for lockfiles a commit holds. This one
# is written here, with the gems the fledge it locks depends on.
BUNDLE_FROZEN=false bundle lock
BUNDLE_FROZEN=false bundle lock --add-platform "$platform"
# The lockfile names the Bundler that wrote it (BUNDLED WITH), which
# bundle exec switches to wherever the runtime's Bundler is another, as
# fledge build ships it, checked against the lockfile's checksum for it.
# Bundler writes that checksum only when it was installed as a gem, as
# fledge build's refusal advises. macOS has no timeout command, so Ruby
# ends the download after 300 seconds.
bundler=$(bundle --version)
echo "prepare-from.sh: downloading bundler $bundler from rubygems.org, for at most 300 seconds" >&2
ruby -e 'pid = spawn(RbConfig.ruby, "-S", "gem", "install", "bundler", "-v", ARGV[0], "--no-document")
  Thread.new { sleep 300; Process.kill(:KILL, pid) rescue nil }
  Process.wait(pid)
  exit($?.success? == true)' "$bundler"
BUNDLE_FROZEN=false bundle lock --add-checksums
cd "$root"
bundle exec ruby -I lib exe/fledge build -o dist "$work/builder"
