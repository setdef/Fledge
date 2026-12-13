#!/bin/sh

# Lays out examples/lota_pop for a build as a developer lays out a game
# that builds Lota from source. Lota publishes its gems for one Ruby per
# platform, and its source gem cannot build outside a clone of its
# repository (ext/lota/extconf.rb there), so the project's Gemfile takes
# Lota from a clone outside the project, in tmp/lota of Fledge's checkout,
# and fledge build compiles Lota's extension for the runtime's Ruby.
#
# This clones github.com/setdef/Lota at the commit of its tag v0.8.0
# (pinned here by its hash, since a tag can move) into tmp/lota, with
# the submodule that holds LÖVE's sources, as Lota's
# doc/contributors/development.md says ("Get the source"). Then:
#
# - on macOS, for a desktop, it adds the love-apple-dependencies
#   submodule, whose frameworks LÖVE's engine links there.
# - on Linux, for a desktop, it builds LÖVE's libraries into the clone's
#   tmp/dependencies with Lota's tasks, which the clone's extconf.rb
#   asks for: rake sources:fetch and rake dependencies, with the
#   love-appimage-source submodule, run through Lota's bundle, which
#   goes in BUNDLE_PATH (by default the project's vendor/bundle, which
#   fledge build never puts in the app). That needs the Ubuntu packages
#   Lota's bin/apt-packages lists for build, and a Ruby 4.1 with Bundler.
# - on Windows, for a desktop, it builds the same libraries into the
#   same place with Lota's WindowsBuild, as Lota's Windows CI does, with
#   MSYS2's compiler, CMake, and Ninja.
# - for a phone (PROJECT phone), it unpacks Rice under vendor/cache,
#   which a phone's build compiles Lota's extension with (README.md,
#   "Build it with Fledge").
#
#   lota-pop.sh PROJECT [phone]

set -eu

commit=15d36b1e41dc77e2527cacf48c987ab875fca993
tag=v0.8.0
# Rice, a C++ library of headers, at the version Lota's extconf.rb pins,
# and the SHA-256 that rubygems.org lists for its gem.
rice_version=4.12.0
rice_sha256=672c369ca706ff5be46695537f51e1a3db262c1b789af5b967ef477f25111dfd

project=${1:?usage: lota-pop.sh PROJECT [phone]}
target=${2:-desktop}
clone="$project/../../tmp/lota"

sha256_of() {
  if command -v sha256sum > /dev/null; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

# On Windows a link in Lota's repository is checked out as a file holding
# its target, as Git for Windows checks one out unless symbolic links are
# turned on, since an app's .zip there cannot hold a link; and so for a
# phone, whose build packs the app's files with Gradle, which follows a
# link and fails on one into a submodule this clone leaves out.
links=true
case $(uname -s) in MINGW* | MSYS*) links=false ;; esac
[ "$target" != phone ] || links=false
if [ "$(git -C "$clone" rev-parse HEAD 2>/dev/null || true)" != "$commit" ] ||
  [ "$(git -C "$clone" config core.symlinks || echo true)" != "$links" ]; then
  rm -rf "$clone"
  echo "lota-pop.sh: cloning https://github.com/setdef/Lota.git at $tag" >&2
  git clone --quiet --config "core.symlinks=$links" --depth 1 --branch "$tag" https://github.com/setdef/Lota.git "$clone"
  have=$(git -C "$clone" rev-parse HEAD)
  [ "$have" = "$commit" ] || { echo "::error::Lota's $tag is $have, not the pinned $commit" >&2; exit 1; }
fi
git -C "$clone" submodule update --init --depth 1 vendor/love

if [ "$target" = phone ]; then
  # Rice goes under vendor/cache, which fledge build never puts in the
  # app, for the build option --with-rice-dir to name.
  work=$(mktemp -d)
  echo "lota-pop.sh: downloading rice-$rice_version.gem from rubygems.org" >&2
  curl -fsSL --retry 3 --max-time 120 -o "$work/rice-$rice_version.gem" "https://rubygems.org/downloads/rice-$rice_version.gem"
  have=$(sha256_of "$work/rice-$rice_version.gem")
  [ "$have" = "$rice_sha256" ] || { echo "::error::rice-$rice_version.gem is $have, not the pinned $rice_sha256" >&2; exit 1; }
  rm -rf "$project/vendor/cache/rice-$rice_version"
  mkdir -p "$project/vendor/cache"
  gem unpack "$work/rice-$rice_version.gem" --target "$project/vendor/cache" > /dev/null
  rm -rf "$work"
  # Lota 0.8.0's Android host lists fledgeext among the libraries SDL
  # loads by name (MainActivity.getLibraries), and Fledge's Android
  # runtime has no libfledgeext.so any more (CHANGELOG.md), so the list
  # loses it, as a release of Lota that drops it will.
  host="$clone/ext/lota/phone/host/android/src/main/java/org/setdef/fledge/host/MainActivity.java"
  sed -i.orig 's/, "fledgeext"}/}/' "$host"
  rm -f "$host.orig"
  exit 0
fi

case $(uname -s) in
  Darwin)
    git -C "$clone" submodule update --init --depth 1 vendor/love-apple-dependencies
    ;;
  Linux)
    git -C "$clone" submodule update --init --depth 1 vendor/love-appimage-source
    # The packages Lota lists for its build, installed as root, or with
    # sudo where it asks for no password, as on a CI runner; elsewhere
    # the script stops and names them, as Lota's bin/setup does.
    missing=$("$clone/bin/apt-packages" missing build)
    if [ -n "$missing" ]; then
      if [ "$(id -u)" = 0 ]; then
        echo "$missing" | DEBIAN_FRONTEND=noninteractive xargs apt-get install -y -qq
      elif sudo -n true 2>/dev/null; then
        echo "$missing" | sudo -n env DEBIAN_FRONTEND=noninteractive xargs apt-get install -y -qq
      else
        echo "lota-pop.sh: Lota's build needs these Ubuntu packages: $(echo "$missing" | tr '\n' ' ')" >&2
        exit 1
      fi
    fi
    bundle_path=${BUNDLE_PATH:-$(cd "$project" && pwd)/vendor/bundle}
    (
      cd "$clone"
      export BUNDLE_GEMFILE="$PWD/Gemfile" BUNDLE_PATH="$bundle_path"
      bundle install --quiet
      bundle exec rake sources:fetch
      # SYSTEM_CMAKE has love-appimage-source's Makefile build with the
      # CMake on PATH (its Makefile, "CMake setup"), so the CMake
      # installer that sources:fetch downloads is never run.
      SYSTEM_CMAKE=1 bundle exec rake dependencies
    )
    ;;
  MINGW* | MSYS*)
    # As Lota's Windows CI builds them (.github/workflows/windows.yml in
    # Lota's repository, "Build LÖVE's dependencies from source"), with
    # MSYS2's compiler, make, and sh: UCRT64's GCC on x64, CLANGARM64's
    # clang on ARM64, from the MSYS2 RubyInstaller's devkit finds
    # (MSYS2_PATH first), which ruby -rdevkit puts on PATH as gem install
    # does, and CMake and Ninja on PATH. Each archive is checked against
    # the SHA-256 Lota's tasks/windows_build.rb records.
    (
      if [ "$(ruby -e 'print RbConfig::CONFIG["host_cpu"]')" = aarch64 ]; then
        CC=clang CXX=clang++
        export CC CXX
      fi
      cd "$clone"
      ruby -rdevkit -e 'require "./tasks/windows_build"
        build = WindowsBuild.new(sources: WindowsBuild::SOURCES, root: "tmp/dependencies")
        build.fetch
        build.dependencies'
    )
    # What the build unpacked and compiled beside the libraries, which
    # neither Lota's extension nor a later build reads (WindowsBuild skips
    # a build its stamp says is current). It holds paths longer than the
    # 260 characters makensis can open, such as HarfBuzz's test fonts,
    # and the app carries the clone whole.
    for entry in "$clone"/tmp/dependencies/*; do
      case ${entry##*/} in
        installdir | dependencies.stamp) ;;
        *) rm -rf "$entry" ;;
      esac
    done
    ;;
esac
