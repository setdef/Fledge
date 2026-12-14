# frozen_string_literal: true

require "tmpdir"
require_relative "command"

module Fledge
  # Edits a Mach-O file with Xcode's <tt>install_name_tool</tt> and signs
  # the result ad hoc.
  #
  # Apple Silicon runs only signed code, and an edit breaks a file's
  # signature, so every edit is followed by <tt>codesign</tt>. The edit
  # happens on a copy in a temporary folder.
  #
  # Use it for every change <tt>fledge build</tt> makes to a Mach-O file
  # (Fledge::ShippedLibraries, Fledge::RunPaths).
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   Fledge::InstallNameTool.edit(bytes, "-delete_rpath", "/opt/homebrew/lib", name: "xml.bundle")
  #--
  # SPDX-SnippetEnd
  #++
  module InstallNameTool
    # What to install when a tool this module runs is missing.
    INSTALL = "Install Xcode's command line tools (xcode-select --install), which have install_name_tool and codesign."

    # +content+, a Mach-O file, with +arguments+ (the options of
    # <tt>install_name_tool</tt>, without the file) applied and signed
    # ad hoc, as bytes. +name+ is the file's name, which the signature
    # records. Raises Fledge::Error when a tool fails, as when the file
    # has no room for a longer name, or is missing.
    def self.edit(content, *, name:)
      Dir.mktmpdir("fledge-install-name-tool") do |dir|
        file = File.join(dir, name)
        File.binwrite(file, content)
        Command.run("install_name_tool", *, file, install: INSTALL)
        Command.run("codesign", "--force", "--sign", "-", file, install: INSTALL)
        File.binread(file)
      end
    end
  end
end
