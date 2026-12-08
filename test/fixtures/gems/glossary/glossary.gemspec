# frozen_string_literal: true

# A pure-Ruby gem written for Fledge's tests, which phrasebook depends on.
# Fixtures lock it from a gem server no test reaches, and keep its .gem
# file in their vendor/cache, where fledge build and bundle install find it.
Gem::Specification.new do |spec|
  spec.name = "glossary"
  spec.version = "1.0.0"
  spec.authors = ["Fledge"]
  spec.summary = "Words for Fledge's tests, in a gem another gem depends on"
  spec.homepage = "https://github.com/setdef/Fledge/tree/trunk/test/fixtures/gems/glossary"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.files = ["lib/glossary.rb"]
end
