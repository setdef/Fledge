# frozen_string_literal: true

require "tmpdir"
require_relative "binary"
require_relative "macho_edit"

module Fledge
  # The folders of the computer that compiles a gem, taken out of the files
  # its build left.
  #
  # A compiler records where it ran. Xcode's linker lists each object file
  # it read by its path, for a debugger; <tt>__FILE__</tt> is the path the
  # compiler was given; and a Rust library holds the path of each source
  # file that may panic, in the home folder's <tt>.cargo</tt>. So a gem's
  # compiled file tells everyone who has the app the name and the folders
  # of whoever compiled it, and none of those paths leads anywhere on
  # another computer.
  #
  # This class writes underscores over each such folder, as many bytes as
  # it had, so that nothing in a compiled file moves. A Mach-O file is
  # signed again (Fledge::MachoEdit), and keeps the libraries it loads and
  # its run paths as they were, since Fledge::ShippedLibraries looks for a
  # library on this computer by them.
  #
  # Use it for a gem compiled for macOS or iOS.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   folders = Fledge::HiddenFolders.of("/Users/you/greet", env: { "HOME" => "/Users/you" })
  #   folders.hide("built in /Users/you/greet/ext", name: "log.txt") # => "built in /_______________/ext"
  #--
  # SPDX-SnippetEnd
  #++
  class HiddenFolders
    # The variables that hold a folder of the developer's, where a compiler
    # finds what it compiles.
    VARIABLES = %w[HOME USERPROFILE CARGO_HOME RUSTUP_HOME].freeze

    # The temporary folders that every Mac has, which a gem may use by name.
    EVERYONES = %w[/private/tmp /private/var/tmp].freeze

    # +folders+, the home and temporary folders, and the folders in +env+
    # that VARIABLES name.
    def self.of(*folders, env: ENV)
      new([*folders, Dir.tmpdir, *VARIABLES.filter_map { |name| env[name] }].map { |folder| folder.match?(/\A[A-Za-z]:\\/) ? folder.tr("\\", "/") : folder })
    end

    # Notes +folders+, each as it is spelled and as its links lead, but for
    # one with a single name, such as <tt>/tmp</tt>, which says nothing of
    # whose computer it is on.
    def initialize(folders)
      spelled = folders.flat_map { |folder| [folder, (File.realpath(folder) if File.exist?(folder))] }.compact.uniq
      @folders = spelled.select { |folder| folder.match?(%r{\A(?:[A-Z]:)?(?:/[^/]+){2,}\z}i) } - EVERYONES
    end

    # These folders and +folder+.
    def with(folder)
      HiddenFolders.new([*@folders, folder])
    end

    # +content+, the bytes of a file that a message calls +name+, with each
    # of the folders written over. Returns +content+ itself when it holds
    # none.
    def hide(content, name:)
      return content unless held?(content)
      return over(content) unless Binary.format_of(content.byteslice(0, 8).to_s) == :macho

      MachoEdit.change_bytes(content, name:) { |bytes| over(bytes) }
    end

    # +entries+ with the bytes of each file as #hide gives them.
    def hide_in(entries)
      entries.map { |entry| (entry.type == :file) ? entry.with(content: hide(entry.content.to_s, name: entry.path)) : entry }
    end

    # Hides the folders in the file at +path+, a library built for a phone,
    # and takes out its run paths that are absolute, which lead nowhere on a
    # phone. A link there becomes a file of the build's, since what it leads
    # to may not be.
    def hide_in_library(path)
      held = File.binread(path)
      hidden, = MachoEdit.delete_run_paths(hide(held, name: path), name: path) { |rpath| rpath.start_with?("/") }
      return if hidden == held

      File.unlink(path) if File.symlink?(path)
      File.binwrite(path, hidden)
    end

    # Whether +content+ holds the path of one of the folders.
    def held?(content)
      !@folders.empty? && content.b.match?(pattern)
    end

    private def over(content)
      content.b.gsub(pattern) { |folder| "/#{'_' * (folder.bytesize - 1)}" }
    end

    # The folders, the longest first, each to the end of its last name.
    private def pattern
      @pattern ||= /(?:#{@folders.sort_by { |folder| -folder.bytesize }.map { |folder| spellings(folder.b) }.join('|')})(?![A-Za-z0-9_\x80-\xff-])/n
    end

    # A pattern for +folder+: as it is, or, with a drive's letter, as a
    # program on Windows may spell it, with either separator, one or two of
    # it, in any case, and with MSYS2's name for the drive.
    private def spellings(folder)
      drive, path = folder.match(%r{\A([A-Za-z]):(/.*)}m)&.captures
      return Regexp.escape(folder) unless drive

      "(?i:(?:#{drive}:|/#{drive})#{path.to_s.split('/').drop(1).map { |name| "[/\\\\]{1,2}#{Regexp.escape(name)}" }.join})"
    end
  end
end
