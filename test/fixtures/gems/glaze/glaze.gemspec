# frozen_string_literal: true

# A gem written for Fledge's tests whose gemspec names a Rakefile, in
# which it links a shared library of C with no Init function, for its
# Ruby to open by its path through Fiddle, as llhttp-ffi and scrypt name
# Rakefiles in which ffi-compiler links theirs for ffi. The Rakefile
# requires kiln, a gem with a C extension of its own, as ffi-compiler's
# requires ffi. Fixtures lock it from a gem server no test reaches, and
# keep its .gem file in their vendor/cache, where fledge build and
# bundle install find it.
Gem::Specification.new do |spec|
  spec.name = "glaze"
  spec.version = "1.0.0"
  spec.authors = ["Fledge"]
  spec.summary = "A library a Rakefile links for Fiddle to open, for Fledge's tests"
  spec.homepage = "https://github.com/setdef/Fledge/tree/trunk/test/fixtures/gems/glaze"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.files = ["ext/glaze/Rakefile", "ext/glaze/glaze.c", "lib/glaze.rb"]
  spec.extensions = ["ext/glaze/Rakefile"]
  spec.add_dependency "fiddle", "~> 1.1"
  spec.add_dependency "kiln", "~> 1.0"
end
