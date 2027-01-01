# frozen_string_literal: true

module Fledge
  # The <tt>.gem</tt> files of the gems that a runtime's Ruby carries, which
  # RubyGems keeps beside the same gems unpacked. An app runs the unpacked
  # ones, so a build leaves these files out of each app but one that makes
  # others (+build-tools+), which gives them to what it makes.
  #
  # Ruby doesn't install every file of these gems, such as the C headers of an
  # extension, so an app without the <tt>.gem</tt> files lacks those too.
  module PackedGems # :nodoc:
    # Where RubyGems keeps them in a runtime: below the folder of its Ruby,
    # which for iOS is in each slice of Outfit's XCFramework.
    FILES = "{,ruby/,OutfittedRuby.xcframework/*/}lib/ruby/gems/*/cache/*.gem"

    # The paths, relative to the top folder +runtime+ of a runtime, of the
    # files whose gems it has unpacked too.
    def self.unpacked_too(runtime)
      Dir.glob(FILES, base: runtime).select do |path|
        File.directory?(File.join(runtime, File.dirname(path, 2), "gems", File.basename(path, ".gem")))
      end
    end
  end
end
