#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT

# Prints the words after `fledge` that write PHONE's project, in the
# Fledge that TAG names. Fledge after 0.17.0 refuses fledge build PHONE;
# 0.17.0 and earlier take nothing else. installed.yml's jobs run a tag's
# Fledge, and can be run by hand on any tag, so both ask here.
#
#   .github/scripts/phone-project-command.sh v0.18.0 ios   # ios project
#   .github/scripts/phone-project-command.sh v0.17.0 ios   # build ios
set -euo pipefail

tag=$1
phone=$2
if ruby -e 'exit Gem::Version.new(ARGV[0]) > Gem::Version.new("0.17.0") ? 0 : 1' "${tag#v}"; then
  echo "$phone project"
else
  echo "build $phone"
fi
