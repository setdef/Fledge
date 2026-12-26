# frozen_string_literal: true

require "digest"
require "yaml"

# Prints digest=DIGEST, for GITHUB_OUTPUT, of what decides the bundle that
# .github/scripts/alpine-checks.sh installs in Alpine: the image, whose
# Ruby and C library its gems are compiled for, the packages that compile
# them, and the gems that Gemfile.lock locks. runtime/sources.yml holds the
# first two among pins that move several times a day, so a cache keyed by the
# whole file would seldom be found.
#
#   ruby .github/scripts/alpine_bundle_key.rb
#
# It runs on the runner's Ruby, as pinned-images.sh does.
root = File.expand_path("../..", __dir__)
pins = YAML.safe_load_file(File.join(root, "runtime", "sources.yml"))
inputs = [pins.dig("images", "alpine-ruby", "image"), pins.fetch("alpine-packages").sort, File.read(File.join(root, "Gemfile.lock"))]
puts "digest=#{Digest::SHA256.hexdigest(inputs.join("\n"))}"
