# frozen_string_literal: true

require_relative "outfit_archive"
require_relative "unix"

class RuntimeBuilder
  # A runtime on Outfit's ruby (ADR 110): Outfit's ruby as its release
  # publishes it, Outfit's default ruby in a default runtime and its
  # opt-in ruby in a copyleft runtime, with Fledge's launcher, which
  # loads the ruby's shared libruby when it starts
  # (runtime/launcher/loaded_ruby.c); Fledge's bin/ruby in place of
  # Outfit's, linked against that libruby; and Fledge's RubyGems
  # defaults. No other file of Outfit's changes (OutfitArchive), so the
  # build strips, prunes, and relocates none of them. A subclass links
  # the two programs for its system, in #link_programs.
  class Outfit < Unix
    def build(stage)
      OutfitArchive.new(@builder).unpack(stage)
      @prefix = stage
      link_programs(stage, libruby_name(stage))
    end

    # The name libruby gives itself, which programs that link it need and
    # the launcher opens it by: Ruby's LIBRUBY_SONAME, as Outfit's
    # bin/ruby reports it, before Fledge's takes its place.
    private def libruby_name(stage)
      @builder.capture(File.join(stage, "bin", "ruby"), "--disable=gems", "-rrbconfig", "-e", "print RbConfig::CONFIG['LIBRUBY_SONAME']")
    end

    # The launcher's source that points ruby_api.h's functions at the
    # shared libruby it loads when it starts.
    private def ruby_file
      "loaded_ruby.c"
    end
  end
end
