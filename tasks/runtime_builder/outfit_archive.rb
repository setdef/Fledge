# frozen_string_literal: true

require_relative "../../lib/fledge/runtime_join"

class RuntimeBuilder
  # The archive of the ruby of Outfit's a runtime takes (ADR 110), the one
  # RuntimeBuilder#outfit_pin lists, which a recipe unpacks into the
  # runtime it builds: Outfit's files where Fledge::RuntimeJoin puts them,
  # with Fledge's RubyGems defaults added. No file of Outfit's changes, so
  # that the license audit leaves each of them to Outfit's.
  class OutfitArchive
    # The archive +builder+'s runtime takes.
    def initialize(builder)
      @builder = builder
    end

    # Lays the ruby out in the runtime at +stage+ (Fledge::RuntimeJoin).
    # Each folder +library+ (a glob in the ruby's folder,
    # <tt>lib/ruby</tt> by default) matches is a Ruby library, which gets
    # Fledge's RubyGems defaults: an iOS ruby holds one in each slice of
    # its XCFramework.
    def unpack(stage, library: File.join("lib", "ruby"))
      join = Fledge::RuntimeJoin.new(@builder.platform)
      join.unpack(@builder.fetch_pin(@builder.outfit_pin), into: stage)
      libraries = Dir.glob(File.join(stage, join.folder, library))
      raise "Outfit's ruby holds no Ruby library at #{library}" if libraries.empty?

      libraries.each { |each| @builder.install_rubygems_defaults(each) }
    end
  end
end
