#!/bin/sh

# Prints the Ruby a job's ruby/setup-ruby installs: mise.toml's pin, the
# Ruby every other job and every contributor runs, since fledge build
# takes the runtime of the Ruby that runs it.
#
#   ruby-pin.sh
#
# On Windows, RubyInstaller publishes no build of a preview, so for a
# preview or a release candidate it prints head there, RubyInstaller's
# rolling build of Ruby's master. No runtime is built from such a build, and the
# parity check compares an app with the runtime's own Ruby, never with
# this one. A pin that names a release prints itself on every system.

set -eu

pin=$(sed -n 's/^ruby = { version = "\([^"]*\)".*/\1/p' mise.toml)
[ -n "$pin" ] || { echo "ruby-pin.sh: mise.toml pins no Ruby" >&2; exit 1; }

case "${RUNNER_OS:-}:$pin" in
  Windows:*-*) echo head ;;
  *) echo "$pin" ;;
esac
