# frozen_string_literal: true

require "fileutils"

class RuntimeBuilder
  # What every macOS recipe does with the launcher and bin/ruby: compile
  # them with clang's analyzer and Hardening's flags for the oldest macOS
  # an app runs on, link them, strip them, and sign them ad hoc, since
  # Apple Silicon runs only signed code. A recipe that includes it is a
  # Unix.
  module DarwinPrograms
    def finish(_stage); end

    def hardening_kind
      :darwin
    end

    # Compiles +sources+ with +flags+ into the program +output+, linked
    # with +libraries+, and raises when it links any library but those
    # macOS ships and +allowed+.
    private def link_darwin(output, sources, flags: [], libraries: [], allowed: [])
      cc = ENV.fetch("CC", "clang")
      sources.each do |source|
        report = File.join(@build_dir, "#{File.basename(source, '.c')}.plist")
        @builder.run(cc, "--analyze", "-Xclang", "-analyzer-werror", "-std=gnu11", *flags, *includes, source, "-o", report)
      end
      FileUtils.mkdir_p(File.dirname(output))
      minimum = "-mmacosx-version-min=#{Fledge::Platform::MACOS_MINIMUM}"
      objects = compile_objects(cc, output, sources, minimum, *Hardening::COMPILE.fetch(:darwin), *flags)
      @builder.run(cc, minimum, *objects, *Hardening::LINK.fetch(:darwin),
        *libraries, *frameworks(sources), "-ldl", "-lobjc", "-lpthread", "-o", output)
      @builder.run("strip", "-x", output)
      @builder.run("codesign", "--sign", "-", "--force", output)
      check_libraries(output, allowed)
    end

    private def os_file
      "darwin.c"
    end

    # documents.c, which takes the launch's Open Documents Apple event,
    # is the launcher's alone: bin/ruby is never started by Launch
    # Services.
    private def launcher_os_files
      ["documents.c"]
    end

    # CoreFoundation for every program; the Apple Event Manager
    # (CoreServices) and Carbon's event queue (HIToolbox) for the one
    # that compiles documents.c.
    private def frameworks(sources)
      names = ["CoreFoundation"]
      names += %w[CoreServices Carbon] if sources.any? { |source| File.basename(source) == "documents.c" }
      names.flat_map { |name| ["-framework", name] }
    end

    private def check_libraries(output, allowed)
      libraries = @builder.capture("otool", "-L", output).lines.drop(1).map { |line| line.strip.split.first.to_s }
      foreign = libraries.reject { |library| library.start_with?("/usr/lib/", "/System/Library/") || allowed.include?(library) }
      raise "#{File.basename(output)} links libraries macOS does not ship: #{foreign.join(', ')}" unless foreign.empty?
    end
  end
end
