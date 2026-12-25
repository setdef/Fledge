#!/usr/bin/env bash

# Runs, in the manylinux image of a glibc Linux platform's default
# runtime, Fledge built as an app on that runtime, and tested
# (test/integration/fledge_app_test.rb), so that the gems the build
# compiles, for Fledge and for the app, need no newer glibc than the
# runtime does. linux-runtime.sh PLATFORM app RUNTIMES OUT starts it:
#
#   glibc-app.sh MISE
#
# MISE is a mise that runs on any glibc (.config/ci-pins.yml's musl
# build), as the image sees it. With it the script installs what
# mise.toml pins for the build: Outfit's ruby, which runs Fledge, and
# Rust and libclang, which compile ferro-kdl. The image gives the C
# compiler and binutils.
#
# The checkout is mounted at /fledge, the download folder at
# /cache/fledge/downloads with XDG_CACHE_HOME=/cache, the folder of the
# runtimes at /runtimes, and the folder the app goes into at /fledge-app.
# The trap hands back what the container wrote (hand-back.sh).

set -euo pipefail
mise=${1:?usage: glibc-app.sh MISE}
trap '.github/scripts/hand-back.sh /fledge /cache/fledge /fledge-app' EXIT

git config --global --add safe.directory /fledge
install -m 755 "$mise" /usr/local/bin/mise
export MISE_TRUSTED_CONFIG_PATHS=/fledge MISE_AUTO_INSTALL=false
.github/scripts/mise-install.sh ruby rust http:libclang
environment=$(mise env -s bash)
eval "$environment"
bundle install --quiet
bundle exec ruby tasks/app_downloads.rb
FLEDGE_RUNTIME_DIR=/runtimes FLEDGE_RUNTIME_DIR_UNCHECKED=1 FLEDGE_REQUIRE_RUNTIME=1 FLEDGE_APP_OUT=/fledge-app \
  bundle exec ruby -Itest test/integration/fledge_app_test.rb --verbose
