# frozen_string_literal: true

# A gem written for Fledge's tests with a C extension that links a C
# library the gem carries, abacus, which its extconf.rb compiles first
# with cookbook, as sqlite3's compiles SQLite with mini_portile2.
#
# This is its source build. Fixtures also lock a build of it for each
# platform Fledge builds for, as sqlite3 2.10.2's precompiled builds are
# locked, which test/support/fixture_gems.rb makes from this one: each
# admits only Rubies older than 4.1, as those builds of sqlite3 do, so a
# runtime's Ruby takes the source build and compiles it. Fixtures lock it
# from a gem server no test reaches, and keep its .gem files in their
# vendor/cache, where fledge build and bundle install find them.
Gem::Specification.new do |spec|
  spec.name = "ledger"
  spec.version = "1.0.0"
  spec.authors = ["Fledge"]
  spec.summary = "A C extension that links a C library it carries, for Fledge's tests"
  spec.homepage = "https://github.com/setdef/Fledge/tree/trunk/test/fixtures/gems/ledger"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.files = ["ext/ledger/extconf.rb", "ext/ledger/ledger_native.c", "lib/ledger.rb", "vendor/abacus/abacus.c", "vendor/abacus/abacus.h"]
  spec.extensions = ["ext/ledger/extconf.rb"]
  spec.add_dependency "cookbook", "~> 1.0"
end
