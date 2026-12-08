# frozen_string_literal: true

# A gem written for Fledge's tests whose C extension links GObject
# introspection's libgirepository and loads a typelib by its name while
# the app runs, as ruby-gnome's gems load theirs. Fixtures lock it from a
# gem server no test reaches, and keep its .gem file in their
# vendor/cache, where fledge build and bundle install find it.
Gem::Specification.new do |spec|
  spec.name = "atlas"
  spec.version = "1.0.0"
  spec.authors = ["Fledge"]
  spec.summary = "A C extension that loads a typelib by its name, for Fledge's tests"
  spec.homepage = "https://github.com/setdef/Fledge/tree/trunk/test/fixtures/gems/atlas"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.files = ["ext/atlas/atlas_native.c", "ext/atlas/extconf.rb", "lib/atlas.rb"]
  spec.extensions = ["ext/atlas/extconf.rb"]
end
