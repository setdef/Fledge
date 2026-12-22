# frozen_string_literal: true

source "https://rubygems.org"

# Specify your gem's dependencies in fledge.gemspec

# The gems of the gemspec's that no gem server holds, each from one of
# Ferro's tags, which Bundler compiles where it installs it: mise.toml
# installs the Rust and libclang that takes. The Fledge app's build
# compiles them once, so a person who installs the app compiles nothing.
gem "ferro-kdl", github: "setdef/Ferro", tag: "ferro-kdl/v0.6.0", glob: "gems/kdl/*.gemspec"
gem "ferro-usage_lib", github: "setdef/Ferro", tag: "ferro-usage_lib/v0.12.0", glob: "gems/usage_lib/*.gemspec"
gemspec

# The tools that test, lint, and document Fledge. A computer that only
# runs fledge from this checkout, as CI's legs that build apps do, installs the
# gemspec's gems alone with bundle config set without development.
group :development do
  gem "irb"
  gem "rake", "~> 13.0"

  gem "minitest", "~> 6.0"

  gem "rubocop", "~> 1.21"
  gem "rubocop-minitest", "~> 0.38"
  gem "rubocop-rake", "~> 0.7"
  gem "rubycritic", "~> 4.11"
  gem "ostruct", "~> 0.6.3"
  gem "inch", "~> 0.4"
  gem "flog", "4.8.0"
  gem "steep"
  gem "rdoc", "~> 8.1"
end

# Takes the desktop input lock around local runs that can take focus or
# the pointer, such as a phone simulator. Pinned to
# a tag, and Gemfile.lock records its commit; nothing Fledge ships loads it.
gem "desktop_input_lock", git: "https://github.com/setdef/DesktopInputLock.git",
  tag: "v0.1.0", group: :development
