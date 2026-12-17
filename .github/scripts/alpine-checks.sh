#!/bin/sh

# Runs, in Alpine (runtime/sources.yml's images.alpine-ruby), the checks
# that a glibc Linux leg of ci.yml runs on its runner, on a musl Linux
# platform's runtimes in /runtimes:
#
#   alpine-checks.sh PLATFORM
#
# every test, both tiers, so that test/integration/built_app_test.rb
# builds and runs real apps (FLEDGE_REQUIRE_RUNTIME); then the parity
# check, and on the opt-in runtime too when OPT_IN is true, which the
# step sets when the two runtimes hold different files outside notices/.
#
# The checkout is mounted at /fledge, and the runner's download folder at
# /cache/fledge/downloads, with XDG_CACHE_HOME=/cache. It installs what
# the checks need (alpine-packages.sh tests), and mise's musl build,
# pinned in .config/ci-pins.yml, which installs usage from mise.toml's
# pin, since Alpine packages none. Ruby's Docker images set
# BUNDLE_APP_CONFIG, which would keep Bundler from reading each test
# project's .bundle/config, so it is unset. The trap hands back what the
# container wrote (.github/scripts/hand-back.sh).

set -eu
platform=${1:?usage: alpine-checks.sh PLATFORM}
trap '.github/scripts/hand-back.sh /fledge /cache/fledge' EXIT

.github/scripts/alpine-packages.sh tests
unset BUNDLE_APP_CONFIG
git config --global --add safe.directory /fledge
bundle install
export FLEDGE_RUNTIME_DIR=/runtimes FLEDGE_RUNTIME_DIR_UNCHECKED=1

# mise trusts this checkout's mise.toml, and leaves Ruby to the image.
export MISE_TRUSTED_CONFIG_PATHS=/fledge MISE_DISABLE_TOOLS=ruby
mise=$(ruby .github/scripts/fetch_pin.rb mise hosts "$platform")
install -m 755 "$mise" /usr/local/bin/mise
.github/scripts/mise-install.sh usage
# mise keeps usage at the top of its install folder, not in bin/.
PATH="$(mise bin-paths usage | paste -sd: -):$PATH"
typelibs=$(mktemp -d)
.github/scripts/hide-typelib.sh "$typelibs"
export PATH GI_TYPELIB_PATH="$typelibs" FLEDGE_REQUIRE_TYPELIBS=1 FLEDGE_REQUIRE_MKSQUASHFS=1
FLEDGE_REQUIRE_RUNTIME=1 bundle exec ruby tasks/parallel_runs.rb tests "$platform" -- --verbose
bundle exec rake parity
if [ "${OPT_IN:-}" = true ]; then
  bundle exec rake "parity[$platform,optin]"
fi
