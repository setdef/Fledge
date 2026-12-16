#!/bin/sh

# Prints the app's name in the name of the folder or archive fledge
# build wrote for it, NAME-PLATFORM, so that a delivery script finds the
# app's program, NAME, inside it:
#
#   app-name.sh NAME-PLATFORM
#
# PLATFORM is CPU-OS, such as arm64-darwin or x86_64-linux.
#
# This is POSIX sh on purpose: nothing here may need Ruby.

set -eu

echo "${1%-*-*}"
