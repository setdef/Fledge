# frozen_string_literal: true

require "fileutils"
require_relative "../../lib/fledge/binary"

class RuntimeBuilder
  # What every glibc Linux runtime's build checks and adds, whichever
  # Ruby the runtime carries: that each program it compiles loads only
  # glibc's libraries and those the runtime ships, from where its RPATH
  # leads; that no file of the runtime needs a newer glibc than the
  # platform's floor; and AppImage's runtime in tools/.
  class GlibcRuntime
    # The shared libraries of glibc's that any program may need.
    SYSTEM = /\A(?:libc\.so\.6|libm\.so\.6|libdl\.so\.2|libpthread\.so\.0|librt\.so\.1|ld-linux[-\w.]*\.so\.\d)\z/

    def initialize(builder)
      @builder = builder
    end

    # Raises unless the program +output+ has the RPATH +rpath+, or none
    # when +rpath+ is nil, and no RUNPATH, which LD_LIBRARY_PATH would
    # override; and unless every library it needs is glibc's (SYSTEM) or
    # matches one of +libraries+ (each a name or a Regexp).
    def check_links(output, rpath:, libraries: [])
      dynamic = @builder.capture("readelf", "-d", output)
      raise "#{output} has a RUNPATH, which LD_LIBRARY_PATH overrides" if dynamic.include?("(RUNPATH)")
      raise "#{output} has an RPATH, and needs none" if rpath.nil? && dynamic.include?("(RPATH)")
      raise "#{output} has no RPATH of #{rpath}" if rpath && !dynamic.include?("Library rpath: [#{rpath}]")

      needed = dynamic.scan(/\(NEEDED\)\s+Shared library: \[([^\]]+)\]/).flatten
      foreign = libraries.reduce(needed.grep_v(SYSTEM)) { |left, library| left.grep_v(library) }
      raise "#{output} needs libraries a runtime does not ship: #{foreign.join(', ')}" unless foreign.empty?
    end

    # Puts AppImage's runtime into +stage+'s tools/, and raises, naming
    # each, when a file of the runtime in +stage+ needs a newer glibc than
    # the platform's floor, which every app built on the runtime would
    # inherit.
    def finish(stage)
      copy_appimage_runtime(File.join(stage, "tools", "appimage-runtime"))
      floor = @builder.platform.glibc_minimum.to_s
      late = GlibcRuntime.above_floor(stage, floor, readers: Fledge::Binary::Readers.local("linux"))
      raise "these need a glibc newer than #{floor}, the floor of #{@builder.platform} apps: #{late.join(', ')}" unless late.empty?
    end

    # Each ELF file in +stage+ that needs a newer glibc than +floor+, as
    # "PATH (VERSION)", PATH relative to +stage+: the newest GLIBC_
    # symbol version it references, as Fledge::NativeBuild::Floors reads
    # a compiled gem's.
    def self.above_floor(stage, floor, readers:)
      files = Dir.glob("**/*", base: stage).sort.map { |path| File.join(stage, path) }
      Fledge::Binary.read(files, readers:).filter_map do |path, binary|
        found = binary.glibc_minimum
        "#{path.delete_prefix("#{stage}/")} (#{found})" if found && Gem::Version.new(found) > Gem::Version.new(floor)
      end
    end

    # AppImage's type 2 runtime, the program at the front of every
    # AppImage, as AppImageRuntime builds it in Alpine, since it links
    # musl statically: the glibc image has no musl, so
    # .github/scripts/glibc-runtime.sh builds it in Alpine first and names
    # the file in FLEDGE_APPIMAGE_RUNTIME.
    def copy_appimage_runtime(to, built = ENV.fetch("FLEDGE_APPIMAGE_RUNTIME", nil))
      unless built && File.file?(built)
        raise "a glibc Linux runtime takes AppImage's runtime that .github/scripts/glibc-runtime.sh builds in Alpine " \
          "and names in FLEDGE_APPIMAGE_RUNTIME; build the runtime with that script"
      end

      FileUtils.mkdir_p(File.dirname(to))
      FileUtils.cp(built, to)
      FileUtils.chmod(0o755, to)
    end
  end
end
