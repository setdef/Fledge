#!/usr/bin/env bash

# Builds a Linux runtime (ruby tasks/runtime_builder.rb) in an image: a
# glibc Linux runtime in the manylinux image whose glibc is the runtime's
# floor (Fledge::Platform::LINUX_FLOORS), so that what the builder
# compiles there (the launcher and bin/ruby) needs no newer glibc than
# that, and contains that glibc's start code; and a musl Linux runtime
# in Alpine (runtime/sources.yml's images.alpine-ruby), whose Ruby runs
# the builder, with the packages alpine-packages.sh installs for it.
#
#   .github/scripts/linux-runtime.sh PLATFORM [optin]
#
# runs the build in the image, on a computer of PLATFORM's architecture
# (x86_64-linux, aarch64-linux, x86_64-linux-musl, or
# aarch64-linux-musl), and leaves the runtime where rake runtime leaves
# it, in tmp/runtime/: PLATFORM's default runtime, or with optin its
# opt-in runtime (ADR 111). It runs the
# image with docker, as CI's runners have it, or else with rootless podman,
# which runs without root. On a computer with neither, it unpacks the image
# with crane (go-containerregistry's, which mise.toml pins on Linux) and
# enters it with bubblewrap, which needs no root where the kernel lets
# users make user namespaces, as root of a namespace of its own, with the
# checkout and the downloads bound in as docker binds them. Podman comes before bubblewrap because AppArmor, where it confines
# bubblewrap's children (Ubuntu 26.04), stops Alpine's apk from
# running the scripts of its packages (runtimes.md, "Running the images").
# For glibc, it first downloads the Ruby that runs the build in the image, which has
# no Ruby of its own (runtime/sources.yml's manylinux-ruby), into the
# folder Fledge's builds keep downloads in
# ($XDG_CACHE_HOME/fledge/downloads), checked by its SHA-256, with
# the computer's own Ruby. For the opt-in runtime, the one that has
# AppImage's runtime, it builds that program, which links musl, in Alpine
# before the image (appimage_runtime, below), the same way; a default
# runtime has none, and starts no Alpine container.
#
#   .github/scripts/linux-runtime.sh --in-image PLATFORM KIND ARCHIVE
#
# is what runs in the image: it checks ARCHIVE, that Ruby as the image
# sees it, by its SHA-256 again, and runs the builder with that Ruby,
# for the runtime KIND names, default or optin. It is for this image
# only.
#
#   .github/scripts/linux-runtime.sh PLATFORM app RUNTIMES OUT
#
# builds Fledge as an app on PLATFORM's default runtime, which the folder
# RUNTIMES holds, into the folder OUT, and tests it (glibc-app.sh), in the
# image that runtime builds in, so that the app needs no newer glibc than
# the runtime does. PLATFORM is a glibc one; run-alpine-checks.sh does the
# same for a musl one. It needs docker or podman.
#
# The images are PyPA's, pinned by digest in runtime/sources.yml
# (manylinux): manylinux_2_28 is AlmaLinux 8 with a newer GCC from its
# gcc-toolset, binutils, make, xz, and patchelf, which is everything
# the builder runs, and manylinux_2_39 is AlmaLinux 10 with the same.
# manylinux2014, whose
# glibc is 2.17, would lower the floor further, but its GCC 10 analyzer
# reports a double free in the launcher that is not there, and the
# launcher's analysis stays a gate (runtimes.md, "Traps").
# Move the pins on purpose, and rebuild both platforms.

set -euo pipefail

usage() {
  echo "usage: linux-runtime.sh x86_64-linux|aarch64-linux|x86_64-linux-musl|aarch64-linux-musl [optin]" >&2
  echo "       linux-runtime.sh x86_64-linux|aarch64-linux app RUNTIMES OUT" >&2
  echo "       linux-runtime.sh --in-image x86_64-linux|aarch64-linux default|optin ARCHIVE" >&2
  exit 2
}

# Sets machine, the architecture uname names.
architecture() {
  case $1 in
    x86_64-linux | x86_64-linux-musl) machine=x86_64 ;;
    aarch64-linux | aarch64-linux-musl) machine=aarch64 ;;
    *) usage ;;
  esac
}

# Sets runtime, the words after tasks/runtime_builder.rb that build the
# runtime KIND names: the platform's default runtime, or its opt-in
# runtime.
runtime_kind() {
  case $1 in
    default) runtime=("$platform") ;;
    optin) runtime=("$platform" optin) ;;
    *) usage ;;
  esac
}

# Prints the value at the keys given in runtime/sources.yml.
pin() {
  ruby -ryaml -e 'puts YAML.safe_load_file("runtime/sources.yml").dig(*ARGV)' "$@"
}

# Fledge builds each platform on a computer of that platform, so a
# machine of another architecture is refused rather than emulated.
same_machine() {
  local here
  here=$(uname -m)
  [ "$here" = arm64 ] && here=aarch64
  if [ "$here" != "$machine" ]; then
    echo "linux-runtime.sh: $platform is built on $machine, and this computer is $here" >&2
    exit 1
  fi
}

# Prints IMAGE with its registry, so that podman can pull it on a computer
# without a list of registries.
qualified() {
  case $1 in
    */*) echo "$1" ;;
    *) echo "docker.io/library/$1" ;;
  esac
}

# Sets runner, the program that runs the images (docker, or else podman, or
# nothing where neither is a command), and owner, the option that has a
# container hand back what it wrote to this account. Docker's root is the
# computer's root, so it needs the owner. Rootless podman's root is this
# account, so what the container wrote there is the account's already, and
# an owner, whose ID is another user's inside the namespace, would take it
# away. A docker command may be podman's (podman-docker), which says so.
container_runner() {
  runner=
  owner=()
  if command -v docker >/dev/null; then
    runner=docker
  elif command -v podman >/dev/null; then
    runner=podman
  else
    return 0
  fi
  if [[ $("$runner" --version) == *podman* ]] &&
    [ "$("$runner" info --format '{{.Host.Security.Rootless}}')" = true ]; then
    return 0
  fi
  owner=(-e FLEDGE_OWNER="$(id -u):$(id -g)")
}

in_image() {
  same_machine
  local archive=$1 sha256 driver=/tmp/driver
  sha256=$(sed -n '/^manylinux-ruby:$/,/^[a-z]/p' runtime/sources.yml |
    sed -n "/^    $platform:\$/,/sha256:/{/sha256:/{s/^ *sha256: *//p;q;};}")
  echo "$sha256  $archive" | sha256sum --strict -c -
  mkdir -p "$driver"
  tar -xzf "$archive" -C "$driver" --no-same-owner
  PATH="$(dirname "$(find "$driver" -maxdepth 3 -path '*/bin/ruby' -print -quit)"):$PATH"
  export PATH CC=gcc
  ruby -v
  # sed, not head, reads each to its end, so that no program dies of
  # SIGPIPE under pipefail.
  gcc --version | sed -n 1p
  ldd --version | sed -n 1p

  local status=0
  ruby tasks/runtime_builder.rb "${runtime[@]}" || status=$?
  # The checkout and the downloads are the caller's:
  # hand back what the build wrote there, tmp, which the build may have
  # made, included, since the runner's next step writes beside tmp/runtime.
  .github/scripts/hand-back.sh /fledge "$XDG_CACHE_HOME/fledge"
  exit "$status"
}

on_host() {
  same_machine
  local root cache archive
  root=$(cd "$(dirname "$0")/../.." && pwd)
  cd "$root"
  cache=${XDG_CACHE_HOME:-$HOME/.cache}/fledge/downloads
  mkdir -p "$cache"
  case $platform in *-musl) in_alpine "$root" "$cache" ;; esac
  archive=$(ruby .github/scripts/fetch_pin.rb manylinux-ruby platforms "$platform")
  case $archive in
    "$cache"/*) ;;
    *) echo "linux-runtime.sh: $archive is not in $cache" >&2; exit 1 ;;
  esac
  local image
  image=$(ruby tasks/runtime_builder.rb glibc-image "${runtime[@]}")
  container_runner
  if [ "$kind" = optin ]; then appimage_runtime "$root" "$cache"; fi
  set -- .github/scripts/linux-runtime.sh --in-image "$platform" "$kind" "/cache/fledge/downloads/${archive#"$cache"/}"
  # The runtime's notices name the commit that built it, which git in the
  # image may not read from a checkout another user owns.
  FLEDGE_COMMIT=$(git rev-parse HEAD)
  export FLEDGE_COMMIT
  if [ -n "$runner" ]; then
    exec "$runner" run --rm -v "$root:/fledge" -v "$cache:/cache/fledge/downloads" \
      -w /fledge -e XDG_CACHE_HOME=/cache -e SOURCE_DATE_EPOCH -e FLEDGE_COMMIT -e FLEDGE_APPIMAGE_RUNTIME \
      ${owner[@]+"${owner[@]}"} "$image" "$@"
  fi
  unprivileged "$image" "$root" "$cache" "$@"
}

# app RUNTIMES OUT: builds and tests Fledge's app in the image of the
# platform's default runtime (glibc-app.sh).
app() {
  same_machine
  local runtimes out root cache mise image mount
  runtimes=$(cd "$1" && pwd)
  mkdir -p "$2"
  out=$(cd "$2" && pwd)
  root=$(cd "$(dirname "$0")/../.." && pwd)
  cd "$root"
  cache=${XDG_CACHE_HOME:-$HOME/.cache}/fledge/downloads
  mkdir -p "$cache"
  mise=$(ruby .github/scripts/fetch_pin.rb mise hosts "$platform-musl")
  case $mise in
    "$cache"/*) ;;
    *) echo "linux-runtime.sh: $mise is not in $cache" >&2; exit 1 ;;
  esac
  image=$(ruby tasks/runtime_builder.rb glibc-image "$platform")
  container_runner
  if [ -z "$runner" ]; then
    echo "linux-runtime.sh: no docker or podman to build the app in $image" >&2
    exit 1
  fi
  local mounts=(-v "$root:/fledge" -v "$cache:/cache/fledge/downloads" -v "$runtimes:/runtimes" -v "$out:/fledge-app")
  while IFS= read -r mount; do
    mounts+=(-v "$mount")
  done < <(.github/scripts/git-mounts.sh "$root")
  exec "$runner" run --rm "${mounts[@]}" -w /fledge -e XDG_CACHE_HOME=/cache -e BUNDLE_FROZEN \
    ${owner[@]+"${owner[@]}"} "$image" .github/scripts/glibc-app.sh "/cache/fledge/downloads/${mise#"$cache"/}"
}

# in_alpine ROOT CACHE: builds the musl runtime in Alpine, whose Ruby
# runs the builder, and exits with the build's status. The opt-in
# runtime takes AppImage's runtime as a glibc one does, from
# appimage_runtime, below, which a glibc build in the same checkout has
# often built already. A runtime built from what it would be built from
# now, which its record says (tasks/runtime_builder.rb runtime-check),
# is used again, and no container starts to install the packages a
# build needs.
in_alpine() {
  local root=$1 cache=$2 image
  if ruby tasks/runtime_builder.rb runtime-check "$root/tmp/runtime" "${runtime[@]}"; then
    exit 0
  fi
  image=$(qualified "$(pin images alpine-ruby image)")
  container_runner
  if [ "$kind" = optin ]; then appimage_runtime "$root" "$cache"; fi
  FLEDGE_COMMIT=$(git rev-parse HEAD)
  export FLEDGE_COMMIT
  set -- sh -c "trap '.github/scripts/hand-back.sh /fledge /cache/fledge' EXIT
    .github/scripts/alpine-packages.sh runtime && ruby tasks/runtime_builder.rb ${runtime[*]}"
  if [ -n "$runner" ]; then
    exec "$runner" run --rm -v "$root:/fledge" -v "$cache:/cache/fledge/downloads" \
      -w /fledge -e XDG_CACHE_HOME=/cache -e SOURCE_DATE_EPOCH -e FLEDGE_COMMIT -e FLEDGE_APPIMAGE_RUNTIME \
      ${owner[@]+"${owner[@]}"} "$image" "$@"
  fi
  local status=0
  unprivileged "$image" "$root" "$cache" "$@" || status=$?
  exit "$status"
}

# appimage_runtime ROOT CACHE: AppImage's runtime links musl
# statically, and the manylinux image has no musl, so it is built first
# in Alpine (runtime/sources.yml's images.alpine-ruby), into the
# checkout, and FLEDGE_APPIMAGE_RUNTIME names it for the build in the
# runtime's image, which puts it in tools/. A program built from what it
# would be built from now, which its record beside it says
# (tasks/runtime_builder.rb appimage-runtime-check), is used again and
# starts no container. The program and its record are removed before a
# build, so that a failed or stopped build leaves neither. The program
# is one for the architecture, whichever C library the runtime's
# platform has, so a musl build names the glibc platform of its
# architecture and takes the program a glibc build left.
appimage_runtime() {
  local root=$1 cache=$2 image built=tmp/appimage-runtime/runtime-$machine glibc=${platform%-musl}
  FLEDGE_APPIMAGE_RUNTIME=/fledge/$built
  export FLEDGE_APPIMAGE_RUNTIME
  if ruby tasks/runtime_builder.rb appimage-runtime-check "$glibc" "$root/$built"; then
    return 0
  fi
  image=$(qualified "$(pin images alpine-ruby image)")
  rm -f "$root/$built" "$root/$built.key.json"
  set -- sh -c "trap '.github/scripts/hand-back.sh /fledge /cache/fledge' EXIT
    .github/scripts/alpine-packages.sh appimage && ruby tasks/runtime_builder.rb appimage-runtime $glibc $built"
  if [ -n "$runner" ]; then
    "$runner" run --rm -v "$root:/fledge" -v "$cache:/cache/fledge/downloads" -w /fledge -e XDG_CACHE_HOME=/cache \
      ${owner[@]+"${owner[@]}"} "$image" "$@"
  else
    unprivileged "$image" "$root" "$cache" "$@"
  fi
}

# unprivileged IMAGE ROOT CACHE COMMAND...: runs COMMAND in IMAGE as
# docker run would, with no daemon and no root, and returns its status.
# crane export writes the image's filesystem, its layers applied in
# order, as one tar; the image's environment is its config's Env. Files
# it writes are already the caller's, so no FLEDGE_OWNER.
unprivileged() {
  local image=$1 root=$2 cache=$3 rootfs status=0 variable
  shift 3
  for variable in crane bwrap; do
    command -v "$variable" >/dev/null || {
      echo "linux-runtime.sh: no docker or podman, and no $variable to run $image without them" >&2
      exit 1
    }
  done
  rootfs=$(mktemp -d "${TMPDIR:-/tmp}/manylinux.XXXXXX")
  crane export "$image" - | tar -x -C "$rootfs" --no-same-owner --delay-directory-restore --exclude='dev/*'
  local environment=()
  while IFS= read -r variable; do
    environment+=(--setenv "${variable%%=*}" "${variable#*=}")
  done < <(crane config "$image" | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("config", "Env")')
  for variable in SOURCE_DATE_EPOCH FLEDGE_COMMIT FLEDGE_APPIMAGE_RUNTIME; do
    [ -z "${!variable:-}" ] || environment+=(--setenv "$variable" "${!variable}")
  done
  bwrap --unshare-user --uid 0 --gid 0 --unshare-pid --unshare-ipc --unshare-uts --die-with-parent \
    --bind "$rootfs" / --proc /proc --dev /dev --tmpfs /tmp --ro-bind /etc/resolv.conf /etc/resolv.conf \
    --bind "$root" /fledge --bind "$cache" /cache/fledge/downloads --chdir /fledge \
    --clearenv "${environment[@]}" --setenv HOME /root --setenv XDG_CACHE_HOME /cache "$@" || status=$?
  # The image keeps some folders read-only, which rm cannot empty.
  chmod -R u+w "$rootfs"
  rm -rf "$rootfs"
  return "$status"
}

if [ "${1:-}" = --in-image ]; then
  platform=${2:-}
  architecture "$platform"
  runtime_kind "${3:-}"
  [ -n "${4:-}" ] || usage
  shift 3
  in_image "$@"
elif [ "${2:-}" = app ]; then
  [ "$#" -eq 4 ] || usage
  platform=$1
  case $platform in *-musl) usage ;; esac
  architecture "$platform"
  app "$3" "$4"
else
  [ "$#" -le 2 ] || usage
  platform=${1:-}
  kind=${2:-default}
  [ "$kind" = optin ] || [ "$#" -le 1 ] || usage
  architecture "$platform"
  runtime_kind "$kind"
  on_host
fi
