# frozen_string_literal: true

# A pure-Ruby gem written for Fledge's tests, which ledger's extconf.rb
# requires to compile the C library ledger carries, as sqlite3's requires
# mini_portile2 to compile SQLite. Fixtures lock it from a gem server no
# test reaches, and keep its .gem file in their vendor/cache, where fledge
# build and bundle install find it.
Gem::Specification.new do |spec|
  spec.name = "cookbook"
  spec.version = "1.0.0"
  spec.authors = ["Fledge"]
  spec.summary = "Compiles a C library a gem carries, for Fledge's tests"
  spec.homepage = "https://github.com/setdef/Fledge/tree/trunk/test/fixtures/gems/cookbook"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.files = ["lib/cookbook.rb"]
end
