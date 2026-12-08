# frozen_string_literal: true

# A gem written for Fledge's tests with a C extension that links a C
# library the gem carries, libtally, which a rule its extconf.rb appends
# to mkmf's Makefile builds, and which that rule adds to LOCAL_LIBS, as
# the ffi gem's extconf.rb appends libffi.mk to build and link the libffi
# it carries. mkmf never sees the library; only make does. Fixtures lock
# it from a gem server no test reaches, and keep its .gem file in their
# vendor/cache, where fledge build and bundle install find it.
Gem::Specification.new do |spec|
  spec.name = "tally"
  spec.version = "1.0.0"
  spec.authors = ["Fledge"]
  spec.summary = "A C extension that links a library its Makefile builds, for Fledge's tests"
  spec.homepage = "https://github.com/setdef/Fledge/tree/trunk/test/fixtures/gems/tally"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.files = [
    "ext/tally/extconf.rb",
    "ext/tally/libtally.mk",
    "ext/tally/tally_native.c",
    "lib/tally.rb",
    "vendor/libtally/tally.c",
    "vendor/libtally/tally.h",
  ]
  spec.extensions = ["ext/tally/extconf.rb"]
end
