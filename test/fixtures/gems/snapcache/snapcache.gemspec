# frozen_string_literal: true

# A pure-Ruby gem written for Fledge's tests that, as a compile cache or a
# generated-code cache does, writes a folder beside its own code when it is
# required, and carries on without it when that folder is read-only.
# Fixtures lock it from a gem server no test reaches, and keep its .gem file
# in their vendor/cache, where fledge build and bundle install find it.
Gem::Specification.new do |spec|
  spec.name = "snapcache"
  spec.version = "1.0.0"
  spec.authors = ["Fledge"]
  spec.summary = "A gem that caches beside its code when it can, for Fledge's tests"
  spec.homepage = "https://github.com/setdef/Fledge/tree/trunk/test/fixtures/gems/snapcache"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.files = ["lib/snapcache.rb"]
end
