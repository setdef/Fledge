#!/usr/bin/env bash

# cut.yml's release of a trunk commit whose CI run passed on every job,
# by a person, for a release that Cutter's release job in ci.yml didn't
# publish: it tags the commit, and release.yml publishes what that run
# built. Cutter's next run on trunk records the release in CHANGELOG.md.
# Each stage runs as a step of one job, so that a token can be minted just
# before the push.
#
#   .github/scripts/release-cut.sh check COMMIT
#   .github/scripts/release-cut.sh tag
#
# check: COMMIT must be on trunk, its run of ci.yml must have passed on
# every job, and its tree must state a version that no tag holds yet, as
# Cutter's version commit makes it. tag: tags COMMIT with that version and
# pushes the tag, which starts release.yml by itself, and waits for that
# run, writing the version to GITHUB_OUTPUT.
#
# What the stages share is in tmp/release-cut.env. The tag is pushed with
# RELEASE_PUSH_TOKEN, a token of the GitHub App whose pushes start the
# workflows they should; a push with the run's own token starts none.
# GH_TOKEN is the token gh uses.
set -euo pipefail

stage=${1:?usage: release-cut.sh check COMMIT | tag}
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
server=${GITHUB_SERVER_URL:-https://github.com}
repository=${GITHUB_REPOSITORY:-setdef/Fledge}
state=tmp/release-cut.env
bot=(-c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com")

say() { echo "$*" | tee -a "$summary"; }

mkdir -p tmp
touch "$state"
# shellcheck source=/dev/null
. "$state"
save() { echo "$1=$2" >>"$state"; }

case "$stage" in
check)
  commit=${2:?usage: release-cut.sh check COMMIT}
  git fetch --quiet --tags origin trunk
  if ! git merge-base --is-ancestor "$commit" FETCH_HEAD; then
    echo "::error::$commit is not on trunk"
    exit 1
  fi
  run=$(ruby tasks/ci_runs.rb green "$commit" --every-job)
  version=$(git show "$commit:lib/fledge/version.rb" | ruby -e 'print STDIN.read[/VERSION = "(.+)"/, 1]')
  if git rev-parse --quiet --verify "refs/tags/v$version" >/dev/null; then
    echo "::error::v$version is tagged already"
    exit 1
  fi
  save commit "$commit"
  save version "$version"
  say "Would release $commit as v$version, proven by $server/$repository/actions/runs/$run."
  ;;

tag)
  : "${RELEASE_PUSH_TOKEN:?RELEASE_PUSH_TOKEN is not set}"
  git "${bot[@]}" tag --annotate "v$version" --message "v$version" "$commit"
  # The push starts release.yml on the tag by itself, as an App's pushes
  # do, so no second run is started.
  git push --quiet "https://x-access-token:${RELEASE_PUSH_TOKEN}@${server#https://}/$repository" "refs/tags/v$version"
  run=
  for _ in $(seq 60); do
    run=$(gh run list --workflow release.yml --event push --commit "$commit" --json databaseId --jq '.[0].databaseId // empty')
    [ -n "$run" ] && break
    sleep 10
  done
  if [ -z "$run" ]; then
    echo "::error::No run of release.yml started for v$version"
    exit 1
  fi
  if ! gh run watch "$run" --exit-status --interval 60 >"tmp/release-cut-$run.txt" 2>&1; then
    say "Red: release.yml on v$version, $server/$repository/actions/runs/$run"
    echo "::error::release.yml on v$version did not pass: $server/$repository/actions/runs/$run"
    exit 1
  fi
  echo "version=$version" >>"${GITHUB_OUTPUT:-/dev/null}"
  say "Released v$version from $commit."
  ;;

*)
  echo "release-cut.sh: no stage $stage" >&2
  exit 64
  ;;
esac
