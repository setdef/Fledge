# frozen_string_literal: true

# Prints, as JSON, the two lists of Outfit's set (RubySpec::OutfitSet) that
# the unpacked archive of outfit-rb/build-tools in ARGV[0] holds, which its
# tasks/ruby_spec.rb defines: RubySpec::FAILING, by platform, and
# RubySpec::Phone::LEFT_OUT. It runs in a separate Ruby process, since it
# loads the builder's code.
#
# That file ends by requiring files of a submodule that the archive lacks,
# after it has defined both lists, so a LoadError is no reason to stop.
# FAILING not defined is, and the message says where loading stopped. A
# builder that defines no LEFT_OUT runs every spec file and example on a
# phone, so left_out is then null: a list that wasn't read would make a
# phone's run load more, and never excuse a failure.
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
if defined?(RubySpec::Phone::LEFT_OUT)
  left_out = RubySpec::Phone::LEFT_OUT.transform_values do |entries|
    { "files" => entries.flat_map(&:files), "examples" => entries.flat_map(&:examples) }
  end
end
puts JSON.generate("failing" => failing, "left_out" => left_out)
