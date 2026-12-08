# frozen_string_literal: true

# A pure-Ruby gem written for Fledge's tests, with a command, chores, that
# a gem-shaped fixture locks in its development group, as an app locks
# rake: a built app sets up that group, as bundle exec does, and the parity
# probe runs its command by name. Fixtures lock it from a gem server no
# test reaches, and keep its .gem file in their vendor/cache, where fledge
# build and bundle install find it.
Gem::Specification.new do |spec|
  spec.name = "chores"
  spec.version = "1.0.0"
  spec.authors = ["Fledge"]
  spec.summary = "A development gem with a command, for Fledge's tests"
  spec.homepage = "https://github.com/setdef/Fledge/tree/trunk/test/fixtures/gems/chores"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.files = ["exe/chores", "lib/chores.rb"]
  spec.bindir = "exe"
  spec.executables = ["chores"]
end
