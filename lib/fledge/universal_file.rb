# frozen_string_literal: true

require "tmpdir"
require_relative "command"
require_relative "install_name_tool"

module Fledge
  # A universal Mach-O file taken apart into the thin file for each
  # processor it holds, and put together again, with Xcode's
  # <tt>lipo</tt>.
  #
  # <tt>install_name_tool</tt> edits every part of a universal file alike
  # and fails when one lacks what it is told to change, so a change that
  # differs by part is made on each part as the thin file it is.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   parts = Fledge::UniversalFile.split(File.binread("xml.bundle"), name: "xml.bundle") # => { "x86_64" => "...", "arm64" => "..." }
  #   Fledge::UniversalFile.join(parts, name: "xml.bundle")
  #--
  # SPDX-SnippetEnd
  #++
  module UniversalFile
    # The thin file of each processor +content+, a universal Mach-O file,
    # holds, by the name <tt>lipo</tt> gives the processor, in the order
    # of the file. +name+ is the file's name. Raises Fledge::Error when
    # <tt>lipo</tt> fails.
    def self.split(content, name:)
      Dir.mktmpdir("fledge-universal-file") do |dir|
        file = File.join(dir, name)
        File.binwrite(file, content)
        Command.run("lipo", "-archs", file, install: InstallNameTool::INSTALL).split.to_h do |arch|
          thin = File.join(dir, "#{arch}.thin")
          Command.run("lipo", file, "-thin", arch, "-output", thin, install: InstallNameTool::INSTALL)
          [arch, File.binread(thin)]
        end
      end
    end

    # The universal file that holds +parts+ (thin files, by the name
    # <tt>lipo</tt> gives their processor), signed ad hoc as
    # InstallNameTool.edit signs what it edits. +name+ is the file's name,
    # which the signature records.
    def self.join(parts, name:)
      Dir.mktmpdir("fledge-universal-file") do |dir|
        thin = parts.map do |arch, bytes|
          File.join(dir, "#{arch}.thin").tap { |path| File.binwrite(path, bytes) }
        end
        file = File.join(dir, name)
        Command.run("lipo", "-create", *thin, "-output", file, install: InstallNameTool::INSTALL)
        Command.run("codesign", "--force", "--sign", "-", file, install: InstallNameTool::INSTALL)
        File.binread(file)
      end
    end
  end
end
