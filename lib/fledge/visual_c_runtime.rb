# frozen_string_literal: true

require_relative "binary"
require_relative "entry"
require_relative "linkage"

module Fledge
  # The DLLs of Microsoft's Visual C++ runtime a Windows app ships when
  # its project asks for <tt>accept-additional-license-obligations
  # { visual-c-runtime }</tt> (Config::VisualCRuntime), copied from the
  # building computer.
  #
  # A gem's DLL built with Visual Studio needs the runtime, which Windows
  # does not include. Microsoft calls copying it into the app's folder
  # local deployment, and limits distributing it to licensed Visual
  # Studio users, a right only the app's developer can hold: so Fledge
  # copies it only when the project asks, only from the computer that
  # builds the app, and nothing Fledge itself publishes carries it.
  #
  # This class finds each DLL the gems need (Linkage#visual_c_libraries)
  # in the app that Fledge is in, whose project chose to ship it, or else
  # in a folder, the building computer's System32, where Microsoft's
  # Visual C++ Redistributable installs it and where the developer's own
  # <tt>bundle exec</tt> loads it from, and each DLL of the runtime those
  # need in turn, as msvcp140.dll needs vcruntime140.dll, read with
  # Fledge::Binary.
  #
  # Use it through Fledge::AppGems.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   runtime = Fledge::VisualCRuntime.new(["MSVCP140.dll"], folder: 'C:\Windows\System32')
  #   runtime.entries("ruby/bin").map(&:path)
  #   # => ["ruby/bin/msvcp140.dll", "ruby/bin/vcruntime140.dll", ...]
  #--
  # SPDX-SnippetEnd
  #++
  class VisualCRuntime
    # The building computer's System32 by +env+, the folder Windows'
    # Visual C++ Redistributable installs the runtime in ("Deployment in
    # Visual C++", Central deployment).
    def self.system32(env)
      File.join(env["SystemRoot"] || 'C:\Windows', "System32")
    end

    # Finds +names+, the runtime's DLLs the gems need, in +held+, the folder of
    # the DLLs of an app that has some (Fledge::AppAround#dlls), if one is
    # given, and then in +folder+, reading each for the runtime's DLLs it needs.
    def initialize(names, folder:, held: nil)
      @folder = folder
      @folders = [held, folder].compact.select { |each| File.directory?(each) }
      @found = {} # : Hash[String, String]
      @missing = [] # : Array[String]
      gather(names)
    end

    # Why the app cannot ship the runtime, one sentence for each DLL the
    # folder lacks, or none.
    def problems
      @missing.map do |name|
        "#{name}, of Microsoft's Visual C++ runtime, which accept-additional-license-obligations { visual-c-runtime } copies into the app from " \
          "#{@folder}, is not there. Install Microsoft's Visual C++ Redistributable on this computer, which puts it there."
      end
    end

    # Where each DLL the app ships was found, by the name its folder gives it.
    def sources
      @found.sort.to_h
    end

    # The files that carry the runtime in the app's folder +into+, each by
    # the name the folder gives it.
    def entries(into)
      sources.map { |name, path| Entry.file("#{into}/#{name}", File.binread(path)) }
    end

    # Adds each of +names+ that a folder holds to the found, with the
    # runtime's DLLs it needs, and each other to the missing.
    private def gather(names)
      queue = names.dup
      until queue.empty?
        name = queue.shift.to_s
        next if (@found.keys + @missing).any? { |seen| seen.casecmp?(name) }

        path = locate(name)
        next @missing << name unless path

        @found[File.basename(path)] = path
        queue.concat(Binary.parse({ path => File.binread(path) }).fetch(path).needed.grep(Linkage::VISUAL_C_RUNTIME))
      end
    end

    # The path of the DLL +name+ in the first folder that has it, or +nil+.
    private def locate(name)
      @folders.each do |folder|
        file = Dir.children(folder).find { |child| child.casecmp?(name) }
        return File.join(folder, file) if file
      end
      nil
    end
  end
end
