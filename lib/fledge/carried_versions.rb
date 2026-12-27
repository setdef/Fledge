# frozen_string_literal: true

require_relative "error"
require_relative "locked_gem"

module Fledge
  # The gems a runtime carries, for an error about one that an app locks at
  # another version.
  #
  # An app ships what its Gemfile.lock locks, so a gem that Ruby carries,
  # such as fiddle, is compiled from source when the lockfile locks another
  # version of it, and a new release of Fledge can bring another version.
  # Locking the carried one is then a way past a gem that doesn't compile or
  # that can't ship, which nothing in the failure says.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   carried = Fledge::CarriedVersions.new(["fiddle-1.1.9"], lockfile: "/path/to/project/Gemfile.lock")
  #   carried.advised(error, locked).message.lines.first # => "Fledge's Ruby carries fiddle at version 1.1.9, ..."
  #--
  # SPDX-SnippetEnd
  #++
  class CarriedVersions
    # [names] The full name of every gem the runtime has
    #         (Fledge::RuntimeContents#gems).
    # [lockfile] The path of the lockfile that locks the app's gems.
    def initialize(names, lockfile:)
      @names = names
      @lockfile = lockfile
    end

    # +error+ as a Fledge::Error whose message first says, for each gem it
    # is about that +locked+ takes from a gem server at a version the
    # runtime doesn't carry, which version the runtime carries and how to
    # lock it.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   carried.advised(Fledge::GemError.new("no good", gems: ["msgpack"]), []).message # => "no good"
    #--
    # SPDX-SnippetEnd
    #++
    def advised(error, locked)
      served = locked.grep(LockedGem) # : Array[LockedGem]
      named = served.select { |gem| error.gems.include?(gem.name) || error.gems.include?(gem.to_s) }
      Error.new([*named.filter_map { |gem| advice(gem) }, error.message].join("\n"))
    end

    # What to do about +gem+, when the runtime has it, but not at the
    # version locked.
    private def advice(gem)
      name = gem.name
      carried = versions(name)
      return if carried.empty? || carried.include?(gem.version)

      version = carried.max_by { |each| Gem::Version.new(each) }
      "Fledge's Ruby carries #{name} at version #{version}, and #{@lockfile} locks #{gem.version}: run fledge bundle update #{name} " \
        "to lock #{version}, then build again. Where the Gemfile pins #{name}, or that command locks another version, first write " \
        "gem \"#{name}\", \"#{version}\" in the Gemfile."
    end

    private def versions(name)
      full_name = /\A#{Regexp.escape(name)}-(\d[^-]*)\z/
      @names.filter_map { |each| each[full_name, 1] }
    end
  end
end
