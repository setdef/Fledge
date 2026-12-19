#!/bin/sh

# Prints the version of the Ruby an app runs on, which the app prints as
# RUBY_VERSION, so that a delivery script expects the Ruby of the runtime
# the app was built on and not a version written into the script:
#
#   app-ruby.sh FOLDER
#
# FOLDER is the app's folder that holds lib/ruby: the folder fledge build
# wrote for it, a .deb's /usr/lib/PACKAGE, an AppImage's extracted AppDir,
# or a bundle's Contents/Resources. The version is MAJOR.MINOR.TEENY from
# the one rbconfig.rb in lib/ruby/ABI/ARCH, which is how Ruby builds
# RUBY_VERSION, so a preview of 4.1.0 prints 4.1.0.
#
# This is POSIX sh on purpose: nothing here may need Ruby.

set -eu

fail() {
  echo "::error::app-ruby.sh: $*" >&2
  exit 1
}

folder=$1
# *'s match stops at a slash, so a gem's own rbconfig.rb, deeper in
# lib/ruby/gems, is not among these.
set -- "$folder"/lib/ruby/[0-9]*/*/rbconfig.rb
[ $# -eq 1 ] && [ -f "$1" ] || fail "$folder/lib/ruby holds no one rbconfig.rb in a folder named for a Ruby version: $*"

part() {
  value=$(sed -n "s/^ *CONFIG\\[\"$1\"\\] = \"\\([0-9][0-9]*\\)\"\$/\\1/p" "$rbconfig")
  [ -n "$value" ] || fail "$rbconfig has no $1"
  printf '%s' "$value"
}

rbconfig=$1
major=$(part MAJOR)
minor=$(part MINOR)
teeny=$(part TEENY)
echo "$major.$minor.$teeny"
