# frozen_string_literal: true

require "fileutils"

class RuntimeBuilder
  # What every Linux runtime's build checks and adds, whichever C library
  # its platform has: that each program it compiles loads only the C
  # library's libraries (a subclass's SYSTEM) and those the runtime ships,
  # from where its RPATH leads; and, in an opt-in runtime, AppImage's
  # runtime in tools/. A subclass adds what its C library calls for, in
  # #finish.
  class LinuxRuntime
    def initialize(builder)
      @builder = builder
    end

    # Raises unless the program +output+ has the RPATH +rpath+, or none
    # when +rpath+ is nil, and no RUNPATH, which LD_LIBRARY_PATH would
    # override; and unless every library it needs is the C library's
    # (SYSTEM) or matches one of +libraries+ (each a name or a Regexp).
    def check_links(output, rpath:, libraries: [])
      dynamic = @builder.capture("readelf", "-d", output)
      raise "#{output} has a RUNPATH, which LD_LIBRARY_PATH overrides" if dynamic.include?("(RUNPATH)")
      raise "#{output} has an RPATH, and needs none" if rpath.nil? && dynamic.include?("(RPATH)")
      raise "#{output} has no RPATH of #{rpath}" if rpath && !dynamic.include?("Library rpath: [#{rpath}]")

      needed = dynamic.scan(/\(NEEDED\)\s+Shared library: \[([^\]]+)\]/).flatten
      foreign = libraries.reduce(needed.grep_v(self.class::SYSTEM)) { |left, library| left.grep_v(library) }
      raise "#{output} needs libraries a runtime does not ship: #{foreign.join(', ')}" unless foreign.empty?
    end

    # Puts AppImage's runtime into +stage+'s tools/ when the builder builds
    # an opt-in runtime, the one that has it.
    def finish(stage)
      copy_appimage_runtime(File.join(stage, "tools", "appimage-runtime")) if @builder.opt_in?
    end

    # AppImage's type 2 runtime, the program at the front of every
    # AppImage, as AppImageRuntime builds it in Alpine, since it links
    # musl statically: .github/scripts/linux-runtime.sh builds it in
    # Alpine first and names the file in FLEDGE_APPIMAGE_RUNTIME.
    def copy_appimage_runtime(to, built = ENV.fetch("FLEDGE_APPIMAGE_RUNTIME", nil))
      unless built && File.file?(built)
        raise "a Linux runtime takes AppImage's runtime that .github/scripts/linux-runtime.sh builds in Alpine " \
          "and names in FLEDGE_APPIMAGE_RUNTIME; build the runtime with that script"
      end

      FileUtils.mkdir_p(File.dirname(to))
      FileUtils.cp(built, to)
      FileUtils.chmod(0o755, to)
    end
  end
end
