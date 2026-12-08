# frozen_string_literal: true

# A gem written for Fledge's tests that stands in for rb-sys's rb_sys gem:
# the create_rust_makefile its extconf.rb calls, with the configuration
# and the Makefile variables Fledge relies on, which has Cargo build a
# Rust extension that declares Ruby's C API itself, with no crates. Its
# name is rb_sys because Fledge takes a gem that depends on rb_sys for a
# Rust extension. Fixtures lock it from a gem server no test reaches, and
# keep its .gem file in their vendor/cache, where fledge build and bundle
# install find it.
Gem::Specification.new do |spec|
  spec.name = "rb_sys"
  spec.version = "1.0.0"
  spec.authors = ["Fledge"]
  spec.summary = "A stand-in for rb-sys's create_rust_makefile, for Fledge's tests"
  spec.homepage = "https://github.com/setdef/Fledge/tree/trunk/test/fixtures/gems/rb_sys"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.files = ["lib/rb_sys/mkmf.rb"]
end
