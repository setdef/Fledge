# frozen_string_literal: true

# A gem written for Fledge's tests that carries two compiled libraries, one
# of which needs the other by a name no file of the gem has, as
# raylib-bindings' raygui needs libraylib. The tests compile them for the
# computer they run on into lib/ (test/support/weave.rb), as the gem's
# author would before publishing it, and build the gem from that.
Gem::Specification.new do |spec|
  spec.name = "weave"
  spec.version = "1.0.0"
  spec.authors = ["Fledge"]
  spec.summary = "Libraries that need each other by their own names, for Fledge's tests"
  spec.homepage = "https://github.com/setdef/Fledge/tree/trunk/test/fixtures/weave/weave"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.files = Dir.glob("lib/*", base: __dir__).sort
  spec.add_dependency "fiddle", "~> 1.1"
end
