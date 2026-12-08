# frozen_string_literal: true

# A pure-Ruby gem written for Fledge's tests, which test/fixtures/real_gems
# locks in an optional group that its .bundle/config asks for.
Gem::Specification.new do |spec|
  spec.name = "palette"
  spec.version = "1.0.0"
  spec.authors = ["Fledge"]
  spec.summary = "A gem Fledge's tests take from an optional group"
  spec.homepage = "https://github.com/setdef/Fledge/tree/trunk/test/fixtures/gems/palette"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.files = ["lib/palette.rb"]
end
