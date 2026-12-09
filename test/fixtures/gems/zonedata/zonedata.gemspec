# frozen_string_literal: true

# A pure-Ruby gem written for Fledge's tests that carries zone rules as
# data files in its gem folder, as tzinfo-data does for a computer with no
# zoneinfo, and finds them through RubyGems. Fixtures lock it from a gem
# server no test reaches, and keep its .gem file in their vendor/cache,
# where fledge build and bundle install find it.
Gem::Specification.new do |spec|
  spec.name = "zonedata"
  spec.version = "1.0.0"
  spec.authors = ["Fledge"]
  spec.summary = "Zone rules in data files, for Fledge's tests"
  spec.homepage = "https://github.com/setdef/Fledge/tree/trunk/test/fixtures/gems/zonedata"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.files = ["lib/zonedata.rb", "data/America/New_York", "data/Asia/Kathmandu", "data/Asia/Tokyo"]
end
