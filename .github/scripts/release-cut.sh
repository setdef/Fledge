#!/usr/bin/env bash

# cut.yml's release of a trunk commit whose CI run passed on every job,
# by a person, for a release that Cutter's release job in ci.yml didn't
# publish: it tags the commit, and release.yml publishes what that run
# built. Cutter's next run on trunk records the release in CHANGELOG.md.
# Two of cut.yml's jobs run a stage each, and the job between them tags
# with scripts of its own, so that no process holds the token of the
# GitHub App that pushes the tag while code from the repository runs.
#
#   .github/scripts/release-cut.sh check COMMIT
#   .github/scripts/release-cut.sh wait COMMIT VERSION
#
# check: COMMIT must be on trunk, its run of ci.yml must have passed on
# every job, and its tree must state a version that no tag holds yet, as
# Cutter's version commit makes it. It writes commit and version to
# GITHUB_OUTPUT, for the job that tags. wait: waits for the run of
# release.yml that the push of v$VERSION started on COMMIT, and fails
# unless that run passes.
#
# GH_TOKEN is the token gh uses, the run's own.
set -euo pipefail

stage=${1:?usage: release-cut.sh check COMMIT | wait COMMIT VERSION}
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
server=${GITHUB_SERVER_URL:-https://github.com}
repository=${GITHUB_REPOSITORY:-setdef/Fledge}

say() { echo "$*" | tee -a "$summary"; }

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
  {
    echo "commit=$commit"
    echo "version=$version"
  } >>"${GITHUB_OUTPUT:-/dev/null}"
  say "Would release $commit as v$version, proven by $server/$repository/actions/runs/$run."
  ;;

wait)
  commit=${2:?usage: release-cut.sh wait COMMIT VERSION}
  version=${3:?usage: release-cut.sh wait COMMIT VERSION}
  mkdir -p tmp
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
  say "Released v$version from $commit."
  ;;

*)
  echo "release-cut.sh: no stage $stage" >&2
  exit 64
  ;;
esac
