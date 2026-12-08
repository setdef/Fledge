# frozen_string_literal: true

# A gem written for Fledge's tests with a C extension, which names the
# folder for a processor and system as ffi names it
# (FFI::Platform::ARCH and OS): glaze's Rakefile requires it to choose
# where it builds its library, as ffi-compiler's requires ffi, so a phone
# build compiles it for the computer that runs the Rakefile, and for the
# phone, where glaze's Ruby requires it to find that library. Fixtures
# lock it from a gem server no test reaches, and keep its .gem file in
# their vendor/cache, where fledge build and bundle install find it.
Gem::Specification.new do |spec|
  spec.name = "kiln"
  spec.version = "1.0.0"
  spec.authors = ["Fledge"]
  spec.summary = "A C extension that another gem's Rakefile requires, for Fledge's tests"
  spec.homepage = "https://github.com/setdef/Fledge/tree/trunk/test/fixtures/gems/kiln"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.files = ["ext/kiln/extconf.rb", "ext/kiln/kiln_native.c", "lib/kiln.rb"]
  spec.extensions = ["ext/kiln/extconf.rb"]
end
