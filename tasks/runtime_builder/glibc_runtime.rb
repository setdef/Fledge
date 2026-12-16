# frozen_string_literal: true

require_relative "../../lib/fledge/binary"
require_relative "linux_runtime"

class RuntimeBuilder
  # What a glibc Linux runtime's build checks beyond every Linux
  # runtime's (LinuxRuntime): that its programs load only glibc's
  # libraries of the system's, and that no file of the runtime needs a
  # newer glibc than its floor (RuntimeBuilder#linux_floor).
  class GlibcRuntime < LinuxRuntime
    # The shared libraries of glibc's that any program may need.
    SYSTEM = /\A(?:libc\.so\.6|libm\.so\.6|libdl\.so\.2|libpthread\.so\.0|librt\.so\.1|ld-linux[-\w.]*\.so\.\d)\z/

    # Does what every Linux runtime's build does last (LinuxRuntime#finish),
    # and raises, naming each, when a file of the runtime in +stage+ needs
    # a newer glibc than its floor, which every app built on the runtime
    # would inherit.
    def finish(stage)
      super
      floor = @builder.linux_floor.glibc
      late = GlibcRuntime.above_floor(GlibcRuntime.needing_glibc(stage, readers: Fledge::Binary::Readers.local("linux")), floor)
      raise "these need a glibc newer than #{floor}, the floor of apps on #{@builder.top}: #{late.join(', ')}" unless late.empty?
    end

    # The glibc that each ELF file in +folder+ needs, by the file's path
    # in it: the newest GLIBC_ symbol version it references, as
    # Fledge::NativeBuild::Floors reads a compiled gem's. A file that
    # references none, or that +readers+ can't read, is left out.
    def self.needing_glibc(folder, readers:)
      files = Dir.glob("**/*", base: folder).sort.map { |path| File.join(folder, path) }
      Fledge::Binary.read(files, readers:).filter_map { |path, binary| [path.delete_prefix("#{folder}/"), binary.glibc_minimum] if binary.glibc_minimum }.to_h
    end

    # Each file of +needing+ (GlibcRuntime.needing_glibc) that needs a
    # newer glibc than +floor+, as "PATH (VERSION)".
    def self.above_floor(needing, floor)
      needing.filter_map { |path, found| "#{path} (#{found})" if Gem::Version.new(found) > Gem::Version.new(floor) }
    end
  end
end
