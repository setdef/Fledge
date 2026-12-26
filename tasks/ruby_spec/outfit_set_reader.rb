# frozen_string_literal: true

# Prints, as JSON, the list of Outfit's set (RubySpec::OutfitSet) that the
# unpacked archive of outfit-rb/build-tools in ARGV[0] holds: the examples
# of each platform its tasks/ruby_spec/exceptions.rb names, which may fail,
# skip, or be lacking. It runs in a separate Ruby process, since it loads
# the builder's code.
require "json"

require File.join(ARGV.fetch(0), "tasks", "ruby_spec", "exceptions")

puts JSON.generate(RubySpec::Exceptions::NAMES.keys.to_h { |platform| [platform, RubySpec::Exceptions.examples(platform).keys] })
