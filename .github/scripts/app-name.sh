#!/bin/sh

# Prints the app's name in the name of the folder or archive fledge
# build wrote for it, NAME-PLATFORM, so that a delivery script finds the
# app's program, NAME, inside it:
#
#   app-name.sh NAME-PLATFORM
#
# PLATFORM begins with its processor, as arm64-darwin, x86_64-linux, and
# x86_64-linux-musl do, and its hyphens vary in number, so the script
# takes off everything from the last hyphen before a processor Fledge
# builds for.
#
# This is POSIX sh on purpose: nothing here may need Ruby.

set -eu

name=$1
for cpu in arm64 aarch64 x86_64 x64; do
  case $name in
    *-"$cpu"-*) name=${name%-"$cpu"-*} ;;
  esac
done
echo "$name"
