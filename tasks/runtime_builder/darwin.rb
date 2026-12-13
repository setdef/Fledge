# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "darwin_programs"
require_relative "linked_ruby"

class RuntimeBuilder
  # macOS on a Ruby the runtime's build compiles: link libruby whole into
  # the launcher, which exports its symbols to extensions by default.
  class Darwin < LinkedRuby
    include DarwinPrograms

    # Compiles +sources+ with libruby into the program +output+, which
    # needs no RPATH: it links only libraries macOS ships.
    def compile(output, sources, _rpath)
      static = Dir.glob(File.join(@prefix, "lib", "libruby.*-static.a")).first or raise "#{@prefix} has no static libruby"
      link_darwin(output, sources, libraries: ["-Wl,-force_load,#{static}"])
    end
  end
end
