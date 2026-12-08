#!/usr/bin/env bash

# build-cop.yml's step after build-cop.sh, when tasks/build_cop.rb found
# every red run on trunk since its last green one red for the licensing
# page alone. Takes runtime/audited.yml from the licensing-page artifact
# of RUN, the newest of those runs, writes docs/reference/licensing.md
# from it on trunk's tip (tasks/licensing_page.rb, which keeps of the
# record only what the tip's runtime/licenses.yml asks for), and pushes
# the two files to trunk in a commit of their own. That push starts
# trunk's next run, which judges them with the commits before. When the
# tip holds these files already, as it does while that run is going, it
# pushes nothing.
#
#   .github/scripts/build-cop-licensing.sh RUN
#
# The page is written on the tip rather than taken from the artifact,
# which wrote it on RUN's commit: a later commit may have changed the
# license map or the page's prose. GH_TOKEN is the token gh downloads
# with, and BUILD_COP_PUSH_TOKEN the App's token, which build-cop.sh
# pushes with too.
set -euo pipefail

run=${1:?usage: build-cop-licensing.sh RUN}
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
server=${GITHUB_SERVER_URL:-https://github.com}
repository=${GITHUB_REPOSITORY:-setdef/Fledge}
bot=(-c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com")
url=$server/$repository/actions/runs/$run
files=(docs/reference/licensing.md runtime/audited.yml)

mkdir -p tmp
rm -rf tmp/licensing-page
gh run download "$run" --repo "$repository" --name licensing-page --dir tmp/licensing-page

for _ in 1 2 3; do
  git fetch --quiet origin trunk
  git checkout --quiet --detach FETCH_HEAD
  cp tmp/licensing-page/audited.yml runtime/audited.yml
  ruby tasks/licensing_page.rb
  if git diff --quiet -- "${files[@]}"; then
    echo "Trunk's tip $(git rev-parse --short HEAD) holds the licensing page that run $run wrote; its run judges it." | tee -a "$summary"
    exit 0
  fi
  git add -- "${files[@]}"
  git "${bot[@]}" commit --quiet --file - <<EOF
docs(licensing): bring the licensing page in line with the runtimes

Run $run failed only its "Licensing page is current" job: the
runtimes it built hold what runtime/audited.yml did not record, as a
move of a pin can leave them. Only CI builds every platform's runtime,
so the build cop took runtime/audited.yml from the run's licensing-page
artifact and wrote docs/reference/licensing.md from it, where it would
otherwise revert a commit for two files no one could have written
before the push.

Licensing-run: $url
Provenance: requested
EOF
  if git push --quiet "https://x-access-token:${BUILD_COP_PUSH_TOKEN:?BUILD_COP_PUSH_TOKEN is not set}@${server#https://}/$repository" HEAD:refs/heads/trunk; then
    echo "Took runtime/audited.yml from run $run, and pushed the licensing page to trunk as $(git rev-parse HEAD)." | tee -a "$summary"
    exit 0
  fi
done
echo "::error::trunk moved under every try to push the licensing page that run $run wrote"
exit 1
