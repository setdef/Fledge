#!/usr/bin/env bash

# Prints each folder outside the checkout ROOT that git reads for it, as a
# mount of the folder at its own path, one a line, for the scripts that
# mount the checkout in a container whose git reads it
# (run-alpine-checks.sh, and linux-runtime.sh's app build):
#
#   git-mounts.sh ROOT
#
# When the checkout's .git is a file, as in a git worktree, that is the
# repository's git directory. So is each object folder that the repository
# borrows from (objects/info/alternates, as in a clone made with
# --shared), read-only, since git in the container reads those paths as
# written.

set -euo pipefail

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

git_directory=${1:?usage: git-mounts.sh ROOT}/.git
if [ -f "$git_directory" ]; then
  git_directory=$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)
  echo "$git_directory:$git_directory"
fi
while IFS= read -r borrowed; do
  echo "$borrowed:$borrowed:ro"
done < <(alternates "$git_directory/objects")
