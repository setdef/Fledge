# frozen_string_literal: true

# A gem written for Fledge's tests that carries a native library and the
# data files the library reads. The tests compile the library for the
# computer they run on into lib/lexicon/ (test/support/lexicon.rb), as the
# gem's author would before publishing it.
Gem::Specification.new do |spec|
  spec.name = "lexicon"
  spec.version = "1.0.0"
  spec.authors = ["Fledge"]
  spec.summary = "A native library and the data files it reads, for Fledge's tests"
  spec.license = "MIT"
  spec.files = Dir.glob("lib/**/*", base: __dir__).sort
end
