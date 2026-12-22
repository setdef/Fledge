# frozen_string_literal: true

# Prints, as JSON, the lists of Outfit's set (RubySpec::OutfitSet) that the
# unpacked archive of outfit-rb/build-tools in ARGV[0] holds, which its
# tasks/ruby_spec.rb defines: RubySpec::FAILING, the examples that may fail,
# by platform. It runs in a separate Ruby process, since it loads the
# builder's code.
#
# That file ends by requiring files of a submodule that the archive lacks,
# after it has defined the lists, so a LoadError is no reason to stop;
# lists that are not defined are, and the message says where loading
# stopped.
require "json"

folder = ARGV.fetch(0)
$LOAD_PATH.unshift(File.join(folder, "lib"))
stopped = nil
begin
  require File.join(folder, "tasks", "ruby_spec")
rescue LoadError => stopped
  nil
end

begin
  failing = RubySpec::FAILING.transform_values(&:keys)
rescue NameError => error
  abort "#{error.message}#{" (loading stopped at: #{stopped.message})" if stopped}"
end
puts JSON.generate(failing)
