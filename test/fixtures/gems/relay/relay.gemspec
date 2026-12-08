# frozen_string_literal: true

# A pure-Ruby gem written for Fledge's tests, which test/fixtures/real_gems
# locks from a gem server that wants a login: a mirror on the loopback
# interface (.github/scripts/gem-mirror.rb) serves its .gem file from the
# fixture's mirror folder.
Gem::Specification.new do |spec|
  spec.name = "relay"
  spec.version = "1.0.0"
  spec.authors = ["Fledge"]
  spec.summary = "A gem Fledge's tests take from a gem server that wants a login"
  spec.homepage = "https://github.com/setdef/Fledge/tree/trunk/test/fixtures/gems/relay"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.files = ["lib/relay.rb"]
end
