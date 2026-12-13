# frozen_string_literal: true

require_relative "darwin_programs"
require_relative "outfit"

class RuntimeBuilder
  # macOS on Outfit's ruby (Outfit). Outfit's libruby has the install
  # name @rpath/libruby.4.1.dylib, and every extension its mkmf links
  # lists it by that name with no run path (Outfit's rbconfig.rb has an
  # empty RPATHFLAG), so dyld takes the libruby the launcher loaded for
  # each of them (docs/contributors/design/launcher.md).
  class OutfitDarwin < Outfit
    include DarwinPrograms

    # Links the launcher, which doesn't list libruby, and bin/ruby, which
    # links +libruby+ and finds it in the runtime's lib/, as Outfit's
    # bin/ruby does. Each has a run path to the runtime's lib/, as
    # Outfit's bin/ruby has, since dyld searches the program's run paths
    # when Ruby opens a library by its bare name (Fiddle.dlopen).
    private def link_programs(stage, libruby)
      link_darwin(File.join(stage, "launcher"), launcher_sources, flags: ["-DFLEDGE_LIBRUBY=\"#{libruby}\""],
        libraries: ["-Wl,-rpath,@executable_path/lib"])
      link_darwin(File.join(stage, "bin", "ruby"), ruby_sources, libraries: ["-L#{File.join(stage, 'lib')}", "-lruby", "-Wl,-rpath,@executable_path/../lib"],
        allowed: ["@rpath/#{libruby}"])
    end
  end
end
