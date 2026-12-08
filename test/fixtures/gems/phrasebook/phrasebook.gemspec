# frozen_string_literal: true

# A pure-Ruby gem written for Fledge's tests, which depends on another,
# glossary. Fixtures lock both from a gem server no test reaches, and keep
# their .gem files in their vendor/cache, where fledge build and bundle
# install find them.
Gem::Specification.new do |spec|
  spec.name = "phrasebook"
  spec.version = "1.0.0"
  spec.authors = ["Fledge"]
  spec.summary = "Phrases for Fledge's tests, in a gem that depends on another"
  spec.homepage = "https://github.com/setdef/Fledge/tree/trunk/test/fixtures/gems/phrasebook"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.files = ["lib/phrasebook.rb"]
  spec.add_dependency "glossary", "~> 1.0"
end
