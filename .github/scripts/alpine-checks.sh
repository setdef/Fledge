#!/bin/sh

# Runs, in Alpine (runtime/sources.yml's images.alpine-ruby), the checks
# that a glibc Linux leg of ci.yml runs on its runner, on a musl Linux
# platform's runtimes in /runtimes:
#
#   alpine-checks.sh PLATFORM
#
# when UNIT is true, the unit tests; when INTEGRATION is true, the
# integration tests, so that test/integration/built_app_test.rb builds and
# runs real apps (FLEDGE_REQUIRE_RUNTIME); then the parity check, and on the opt-in
# runtime too when OPT_IN is true, which the step sets when the two
# runtimes hold different files outside notices/. When RUBY_SPEC is true,
# ruby/spec in an app built on the default runtime (tasks/ruby_spec.rb),
# which writes its reports to RUBY_SPEC_OUT. When FLEDGE_APP_OUT names a
# folder, Fledge built as an app on the default runtime, and tested,
# into that folder (test/integration/fledge_app_test.rb).
#
# When GITHUB_OUTPUT names a file, it writes unit=true there once the unit
# tests have passed, and integration=true once the integration tests and the
# parity check have, so that a check after them that fails costs neither its
# pass.
#
# The checkout is mounted at /fledge, and the runner's download folder at
# /cache/fledge/downloads, with XDG_CACHE_HOME=/cache. It installs what
# the checks need (alpine-packages.sh tests), and mise's musl build,
# pinned in .config/ci-pins.yml, which installs usage from mise.toml's
# pin, since Alpine packages none. Ruby's Docker images set
# BUNDLE_APP_CONFIG, which would keep Bundler from reading each test
# project's .bundle/config, so it is unset. The trap hands back what the
# container wrote, in the checkout, the downloads, BUNDLE_PATH, and
# RUBY_SPEC_OUT
# (.github/scripts/hand-back.sh).

set -eu
platform=${1:?usage: alpine-checks.sh PLATFORM}
trap '.github/scripts/hand-back.sh /fledge /cache/fledge ${BUNDLE_PATH:-} ${RUBY_SPEC_OUT:-} ${FLEDGE_APP_OUT:-}' EXIT

.github/scripts/alpine-packages.sh tests
unset BUNDLE_APP_CONFIG
# Only the run of the Fledge app's test below keeps its app there.
app_out=${FLEDGE_APP_OUT:-}
unset FLEDGE_APP_OUT
# No script that a test runs writes there.
output=${GITHUB_OUTPUT:-/dev/null}
unset GITHUB_OUTPUT
git config --global --add safe.directory /fledge
bundle install
# The crates the app's build takes, which the integration tests and its own
# test fetch none of.
if [ "${INTEGRATION:-}" = true ] || [ -n "$app_out" ]; then
  bundle exec ruby tasks/app_downloads.rb
fi
export FLEDGE_RUNTIME_DIR=/runtimes FLEDGE_RUNTIME_DIR_UNCHECKED=1

# mise trusts this checkout's mise.toml, and leaves Ruby to the image:
# Outfit's Linux ruby, which mise.toml pins, links glibc.
export MISE_TRUSTED_CONFIG_PATHS=/fledge MISE_DISABLE_TOOLS=http:outfit-ruby
mise=$(ruby .github/scripts/fetch_pin.rb mise hosts "$platform")
install -m 755 "$mise" /usr/local/bin/mise
.github/scripts/mise-install.sh usage
# mise keeps usage at the top of its install folder, not in bin/.
PATH="$(mise bin-paths usage | paste -sd: -):$PATH"
typelibs=$(mktemp -d)
.github/scripts/hide-typelib.sh "$typelibs"
export PATH GI_TYPELIB_PATH="$typelibs" FLEDGE_REQUIRE_TYPELIBS=1 FLEDGE_REQUIRE_MKSQUASHFS=1
# Each check by its name, which the run's page gives when it fails.
if [ "${UNIT:-}" = true ]; then
  .github/scripts/named-check.sh "The unit tests in Alpine" bundle exec ruby tasks/parallel_runs.rb unit "$platform" -- --verbose
  echo "unit=true" >> "$output"
fi
if [ "${INTEGRATION:-}" = true ]; then
  FLEDGE_REQUIRE_RUNTIME=1 .github/scripts/named-check.sh "The integration tests in Alpine" bundle exec ruby tasks/parallel_runs.rb integration "$platform" -- --verbose
  .github/scripts/named-check.sh "The parity check in Alpine" bundle exec rake parity
  if [ "${OPT_IN:-}" = true ]; then
    .github/scripts/named-check.sh "The parity check in Alpine on the opt-in runtime" bundle exec rake "parity[$platform,optin]"
  fi
  echo "integration=true" >> "$output"
fi
if [ -n "$app_out" ]; then
  FLEDGE_APP_OUT="$app_out" FLEDGE_REQUIRE_RUNTIME=1 .github/scripts/named-check.sh "Fledge as an app in Alpine" bundle exec ruby -Itest test/integration/fledge_app_test.rb --verbose
fi
if [ "${RUBY_SPEC:-}" = true ]; then
  .github/scripts/named-check.sh "ruby/spec in Alpine" bundle exec ruby tasks/ruby_spec.rb "$platform"
fi
