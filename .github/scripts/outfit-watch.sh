#!/usr/bin/env bash

# outfit-watch.yml's one step, on a checkout of trunk's
# runtime/sources.yml.
#
# Starts a run of the pin watch (pin-watch.yml) on trunk, with its push,
# when outfit-rb/builds' newest release is not the release in the outfit
# pin, so that the pin moves soon after Outfit publishes a ruby, and not
# only when GitHub starts the pin watch's daily run. It starts none while
# a run of the pin watch is under way, or when one started after the
# release was published and less than 3 hours ago: that run saw the
# release. A run that left the pin behind (trunk moved under every try,
# or the release lacks a file the pin holds) is tried again once the 3
# hours have passed, so the watch starts at most 8 runs a day.
#
# GH_TOKEN is the token gh uses, which may read the pin watch's runs and
# start one, and GITHUB_REPOSITORY the repository whose pin watch it is.
set -euo pipefail

: "${GITHUB_REPOSITORY:?}"
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
throttle=$((3 * 3600))

# jq.exe writes CRLF, and a CR left on a value matches nothing. The
# script runs on Linux in the workflow, and on Windows in its test.
jq() {
  command jq "$@" | tr -d '\r'
}

say() {
  echo "$*" | tee -a "$summary"
}

pinned=$(awk '/^outfit:/ { found = 1; next } found && /^  version:/ { print $2; exit }' runtime/sources.yml)
[ -n "$pinned" ] || { echo "::error::runtime/sources.yml has no version for the outfit pin"; exit 1; }

mkdir -p tmp
gh api repos/outfit-rb/builds/releases/latest >tmp/outfit-release.json
tag=$(jq -r .tag_name tmp/outfit-release.json)
published=$(jq -r .published_at tmp/outfit-release.json)

if [ "$tag" = "v$pinned" ]; then
  say "The outfit pin is at Outfit's newest release, $tag."
  exit 0
fi

gh api "repos/$GITHUB_REPOSITORY/actions/workflows/pin-watch.yml/runs?per_page=30" >tmp/pin-watch-runs.json
recent=$(jq -r --arg published "$published" --argjson throttle "$throttle" '
  ($published | fromdateiso8601) as $release
  | [.workflow_runs[]
     | select(.status != "completed"
         or ((.created_at | fromdateiso8601) >= $release
           and (.created_at | fromdateiso8601) > now - $throttle))]
  | length' tmp/pin-watch-runs.json)

if [ "$recent" -gt 0 ]; then
  say "Outfit's newest release, $tag, is not the pin, $pinned, and a run of the pin watch is under way or started since $published, less than 3 hours ago."
  exit 0
fi

gh workflow run pin-watch.yml --repo "$GITHUB_REPOSITORY" --ref trunk -f push=true
say "Started the pin watch: Outfit's newest release, $tag (published $published), is not the pin, $pinned."
