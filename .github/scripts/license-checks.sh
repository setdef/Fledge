#!/bin/sh
# The license audit's own checks on one platform's runtimes, as ci.yml's
# x86_64 Linux leg runs them for each runtime its run built: that the
# release assets beside the archive in RUNTIMES are the very notices the
# runtime carries, and an opt-in runtime's notices/sources/ the bundle's
# sources/ byte for byte, as its notices/outfit/sources/ are the bundle's
# outfit/sources/ (a default Windows runtime has the bundle, of NSIS's
# source, and no notices/sources/); that a second audit of the unpacked
# archive agrees with the build's; that the audit still fails when a
# GPL library and a GPL gem are slipped in (.github/scripts/plant_gpl.rb);
# and that the SPDX project's own tool accepts the SBOM. It checks the
# platform's default runtime, and its opt-in runtime (ADR 111) too when
# RUNTIMES holds one, as every platform's artifact does
# (RuntimeBuilder.released).
# It unpacks each runtime into RUNNER_TEMP/audit-PLATFORM, or
# RUNNER_TEMP/audit-PLATFORM-optin, and reads compiled files with the
# LLVM tools FLEDGE_LLVM names.
#
#   license-checks.sh PLATFORM RUNTIMES
set -eu
platform=${1:?usage: license-checks.sh PLATFORM RUNTIMES}
runtimes=${2:?usage: license-checks.sh PLATFORM RUNTIMES}

# check NAME: the checks of the runtime whose assets are named
# fledge-runtime-VERSION-NAME, NAME being the platform's, or with
# -optin after it, its opt-in runtime's.
check() {
  name=$1
  work="$RUNNER_TEMP/audit-$name"
  # The opt-in runtime holds Outfit's opt-in ruby, which the audit takes
  # as Outfit's only when told which runtime the tree is.
  case "$name" in
    *-optin) set -- --opt-in ;;
    *) set -- ;;
  esac
  rm -rf "$work" "$work-bundle"
  mkdir -p "$work"
  tar -xzf "$runtimes"/fledge-runtime-*-"$name".tar.gz -C "$work"
  tree=$(echo "$work"/fledge-runtime-*)
  cmp "$tree/notices/sbom.spdx.json" "$runtimes"/fledge-runtime-*-"$name".spdx.json
  cmp "$tree/notices/NOTICES.txt" "$runtimes"/fledge-runtime-*-"$name"-NOTICES.txt
  # A source bundle comes with a runtime that ships a component whose
  # license asks for its source: a Linux opt-in runtime, glibc's or
  # musl's (libfuse, in AppImage's runtime), a Windows opt-in runtime,
  # and a default Windows runtime (NSIS, whose source the release
  # publishes for the runtime's archive, which holds makensis.exe). Only
  # an opt-in runtime's notices/sources/ holds the bundle's files, since
  # an app copies that folder and a default app contains none of them.
  case "$platform:$name" in
    *-mingw-ucrt:*-optin | *-linux:*-optin | *-linux-musl:*-optin)
      mkdir -p "$work-bundle"
      tar -xzf "$runtimes"/fledge-runtime-*-"$name"-lgpl-sources.tar.gz -C "$work-bundle"
      bundle=$(echo "$work-bundle"/fledge-runtime-*-lgpl-sources)
      diff -r "$bundle/sources" "$tree/notices/sources"
      for folder in "$bundle"/outfit/sources/*; do
        [ -e "$folder" ] || continue
        diff -r "$folder" "$tree/notices/outfit/sources/$(basename "$folder")"
      done
      ;;
    *-mingw-ucrt:*)
      mkdir -p "$work-bundle"
      tar -xzf "$runtimes"/fledge-runtime-*-"$name"-lgpl-sources.tar.gz -C "$work-bundle"
      if [ -e "$tree/notices/sources" ]; then echo "::error::$name's runtime holds notices/sources/, which no default app may contain"; exit 1; fi
      ;;
    *)
      if ls "$runtimes"/fledge-runtime-*-"$name"-lgpl-sources.tar.gz 2>/dev/null; then echo "::error::$name ships no component whose license asks for its source"; exit 1; fi
      if [ -e "$tree/notices/sources" ]; then echo "::error::$name's runtime holds notices/sources/, but ships nothing that asks for its source"; exit 1; fi
      ;;
  esac
  ruby tasks/license_audit.rb --platform "$platform" "$@" --tree "$tree"
  # The tampering goes into a copy, so that the SBOM check reads the
  # runtime as it was built.
  cp -R "$tree" "$work/tampered"
  extension=$(ruby .github/scripts/plant_gpl.rb "$platform" "$work/tampered")
  if ruby tasks/license_audit.rb --platform "$platform" "$@" --tree "$work/tampered" > "$work/tampered.txt"; then
    cat "$work/tampered.txt"
    echo "::error::the audit passed $name's runtime with a GPL library and a GPL gem in it"
    exit 1
  fi
  # A ruby of Outfit's has no component that owns the planted extension
  # (Outfit's files are vouched for, and the planted one is not), so the
  # audit refuses it as unaccounted instead of as an unlisted binary.
  grep -F -e "VIOLATION: unlisted-binary: $extension:" -e "VIOLATION: unaccounted: $extension:" "$work/tampered.txt"
  grep -F "gem-copyleft-1.0.0 is GPL-3.0-only, which Outfit has no ruling on" "$work/tampered.txt"
  pipx run --spec spdx-tools==0.8.3 pyspdxtools -i "$tree/notices/sbom.spdx.json"
}

check "$platform"
for archive in "$runtimes"/fledge-runtime-*-"$platform"-optin.tar.gz; do
  if [ -e "$archive" ]; then check "$platform-optin"; fi
done
