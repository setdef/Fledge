#!/usr/bin/env bash

# Runs .github/scripts/alpine-checks.sh in the pinned Alpine image
# (runtime/sources.yml's images.alpine-ruby), as ci.yml's step and
# rake runtime:prove run it, so that the container's command is written
# once:
#
#   run-alpine-checks.sh PLATFORM RUNTIMES
#
# PLATFORM is a musl Linux platform, and RUNTIMES the folder that holds
# its default and opt-in runtimes, which the container sees as /runtimes.
# The checkout is mounted at /fledge, and the download folder
# ($XDG_CACHE_HOME/fledge/downloads) at /cache/fledge/downloads. When the
# checkout's .git is a file, as in a git worktree, the repository's git
# directory is mounted at its own path too. So is each object folder that
# the repository borrows from (objects/info/alternates, as in a clone made
# with --shared), read-only, since git in the container reads those paths
# as written. The script passes TESTS, RUBY_SPEC, OPT_IN, and BUNDLE_FROZEN
# to alpine-checks.sh as they are. It mounts the folders the container
# writes reports to when the step gives them: RUBY_SPEC_DIR at /ruby-spec,
# with RUBY_SPEC_OUT=/ruby-spec in the container, and FLEDGE_APP_DIR at
# /fledge-app, with FLEDGE_APP_OUT=/fledge-app. GITHUB_STEP_SUMMARY, when
# set, is mounted at /summary.
#
# It runs the image with docker, as CI's runners have it, or else with
# rootless podman, as linux-runtime.sh does (runtimes.md, "Running the
# images"). Docker's root is the computer's root, so the container hands
# back what it wrote to the account that runs this script
# (FLEDGE_OWNER, hand-back.sh); under rootless podman the container's
# root is that account, and no owner is given.

set -euo pipefail

platform=${1:?usage: run-alpine-checks.sh PLATFORM RUNTIMES}
runtimes=${2:?usage: run-alpine-checks.sh PLATFORM RUNTIMES}
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"

# Prints the image runtime/sources.yml pins for Alpine's Ruby, with its
# registry, so that podman can pull it on a computer without a list of
# registries.
image() {
  local pinned
  pinned=$(ruby -ryaml -e 'puts YAML.safe_load_file("runtime/sources.yml").dig("images", "alpine-ruby", "image")')
  case $pinned in
    */*) echo "$pinned" ;;
    *) echo "docker.io/library/$pinned" ;;
  esac
}

# Sets runner, the program that runs the image: docker, or else podman.
# Sets owner, the option that has the container hand back what it wrote
# to this account, which only a root that is not this account needs.
container_runner() {
  owner=()
  if command -v docker >/dev/null; then
    runner=docker
  elif command -v podman >/dev/null; then
    runner=podman
  else
    echo "run-alpine-checks.sh: neither docker nor podman is a command here" >&2
    exit 1
  fi
  if [[ $("$runner" --version) == *podman* ]] &&
    [ "$("$runner" info --format '{{.Host.Security.Rootless}}')" = true ]; then
    return 0
  fi
  owner=(-e FLEDGE_OWNER="$(id -u):$(id -g)")
}

# Prints each object folder that the object folder $1 borrows from
# through objects/info/alternates, as git reads the file, and the folders
# those borrow from: a repository made with clone --shared, or a build
# machine's, holds its history there, and git in the container fails
# without it.
alternates() {
  local file=$1/info/alternates path
  [ -f "$file" ] || return 0
  while IFS= read -r path; do
    case $path in "" | "#"*) continue ;; esac
    path=$(cd "$1" && cd "$path" && pwd)
    echo "$path"
    alternates "$path"
  done <"$file"
}

downloads=${XDG_CACHE_HOME:-$HOME/.cache}/fledge/downloads
mounts=(-v "$root:/fledge" -v "$downloads:/cache/fledge/downloads" -v "$runtimes:/runtimes")
variables=(-e XDG_CACHE_HOME=/cache -e TESTS -e RUBY_SPEC -e OPT_IN -e BUNDLE_FROZEN)
mkdir -p "$downloads"
# In a worktree, .git is a file that holds the path of a folder inside the
# repository's git directory, and git in the container reads that path as
# written, so the directory is mounted where it is on this computer.
git_directory=$root/.git
if [ -f .git ]; then
  git_directory=$(git rev-parse --path-format=absolute --git-common-dir)
  mounts+=(-v "$git_directory:$git_directory")
fi
# The object folders the repository borrows from, which git in the
# container reads at the paths the repository gives.
while IFS= read -r borrowed; do
  mounts+=(-v "$borrowed:$borrowed:ro")
done < <(alternates "$git_directory/objects")
if [ -n "${RUBY_SPEC_DIR:-}" ]; then
  mkdir -p "$RUBY_SPEC_DIR"
  mounts+=(-v "$RUBY_SPEC_DIR:/ruby-spec")
  variables+=(-e RUBY_SPEC_OUT=/ruby-spec)
fi
if [ -n "${FLEDGE_APP_DIR:-}" ]; then
  mkdir -p "$FLEDGE_APP_DIR"
  mounts+=(-v "$FLEDGE_APP_DIR:/fledge-app")
  variables+=(-e FLEDGE_APP_OUT=/fledge-app)
fi
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  mounts+=(-v "$GITHUB_STEP_SUMMARY:/summary")
  variables+=(-e GITHUB_STEP_SUMMARY=/summary)
fi

container_runner
exec "$runner" run --rm "${mounts[@]}" -w /fledge "${variables[@]}" \
  ${owner[@]+"${owner[@]}"} "$(image)" .github/scripts/alpine-checks.sh "$platform"
