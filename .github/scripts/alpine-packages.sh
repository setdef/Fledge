#!/bin/sh

# Installs, in an Alpine 3.24 container, the packages a build there needs,
# pinned by version as the Ubuntu jobs pin theirs:
#
#   alpine-packages.sh runtime  what builds a musl runtime, which
#                               .github/scripts/linux-runtime.sh builds
#                               here: a C toolchain for the launcher and
#                               bin/ruby, binutils, whose readelf, strip,
#                               and objdump the build and its license
#                               audit run, and GNU tar
#   alpine-packages.sh appimage what builds AppImage's runtime
#                               (RuntimeBuilder::AppImageRuntime), which
#                               .github/scripts/linux-runtime.sh builds
#                               here for a glibc runtime: a C toolchain,
#                               meson and samurai for libfuse, and the
#                               static zstd and mimalloc it links
#
# Each package's version is pinned in runtime/sources.yml, under
# alpine-packages, beside this script's checkout, where the pin move can
# rewrite it, and installed as NAME~UPSTREAM: the pinned version with
# its build number (-rN) taken off, which apk takes as a prefix and so
# matches any build of that upstream version. An Alpine branch keeps
# only each package's newest build, so a rebuild of the pinned version
# installs and a new upstream version fails the job until the pin watch
# moves it.

set -eu

case "${1:?usage: alpine-packages.sh runtime|appimage}" in
  runtime) names="build-base gcc musl-dev binutils tar" ;;
  appimage) names="build-base gcc musl-dev make linux-headers binutils tar xz meson samurai zstd-dev zstd-static mimalloc2-dev" ;;
  *)
    echo "alpine-packages.sh: unknown role $1" >&2
    exit 2
    ;;
esac
sources="$(dirname "$0")/../../runtime/sources.yml"
set --
for name in $names; do
  version=$(awk -v name="$name:" '
    /^[^ #]/ { inside = ($0 == "alpine-packages:") }
    inside && $1 == name { print $2; exit }' "$sources")
  if [ -z "$version" ]; then
    echo "alpine-packages.sh: $sources pins no version of $name under alpine-packages" >&2
    exit 2
  fi
  set -- "$@" "$name~${version%-r[0-9]*}"
done
apk add --no-cache "$@"
