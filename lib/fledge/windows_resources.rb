# frozen_string_literal: true

require_relative "error"
require_relative "windows_resources/executable"
require_relative "windows_resources/icon"
require_relative "windows_resources/version_info"

module Fledge
  # Puts an app's identity into its Windows program: its icon and its
  # version information.
  #
  # Explorer, the taskbar, Alt-Tab, and a shortcut show a program's first
  # icon group; Task Manager shows its FileDescription; a Properties
  # dialog shows its ProductName, CompanyName, versions, and copyright. Without
  # them, every app built with Fledge would show the launcher's blank icon and
  # its bare file name.
  #
  # This module writes them, on any computer, since Windows' own call for
  # it, UpdateResource, runs only on Windows: the version information
  # (VersionInfo) and the icon (Icon), in a new resource section of the
  # program (Executable). It sets FileDescription, ProductName, and
  # InternalName to the app's name, OriginalFilename to its program's,
  # CompanyName, LegalCopyright, and Comments when there are a
  # publisher, a copyright, and a description, FileVersion and
  # ProductVersion to the version as written, whose leading numbers are
  # FILEVERSION and PRODUCTVERSION, and the icon. It keeps the launcher's
  # manifest, which makes it aware of long paths and runs it as the person
  # who starts it. A console app gets them too. It writes before the
  # program is signed, and refuses a signed one.
  #
  # Use it through Fledge::Assembly.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   identity = Fledge::App.at("my_app").identity
  #   Fledge::WindowsResources.apply("dist/MyApp-x64-mingw-ucrt/MyApp.exe", identity:)
  #--
  # SPDX-SnippetEnd
  #++
  module WindowsResources
    # The largest part a Windows version number holds: 16 bits.
    MAX_PART = 65_535

    # The numbers a version begins with, though a letter or a hyphen
    # follows the last without a period: 3.4 of 3.4rc1, which .numbers
    # alone reads as 3.
    LEADING_NUMBERS = /\A\d+(?:\.\d+)*/

    # Writes the identity +identity+ into the Windows program at +program+.
    # Raises Fledge::Error when the version cannot be a Windows one, the
    # icon isn't a whole .ico file, or the program can't be rewritten whole.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::WindowsResources.apply("dist/Hello-x64-mingw-ucrt/Hello.exe", identity:)
    #--
    # SPDX-SnippetEnd
    #++
    def self.apply(program, identity:)
      name = File.basename(program)
      version = identity.version
      info = VersionInfo.new(numbers: numbers(version[LEADING_NUMBERS] || version),
        strings: strings(identity, name).merge("FileVersion" => version, "ProductVersion" => version))
      executable = Executable.new(File.binread(program), name:)
      resources = executable.resources.replace(info.resources)
      icon = identity.icon
      resources = resources.replace(Icon.new(File.binread(icon.file("ico")), name: "#{icon.name}.ico").resources(VersionInfo::LANGUAGE)) if icon
      File.binwrite(program, executable.with_resources(resources))
    end

    # The version information's strings for +identity+, whose program is
    # +file_name+: FileDescription, which Task Manager shows, and
    # ProductName and InternalName are its name, and OriginalFilename its
    # program's; Comments is its description, when it has one.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::WindowsResources.strings(identity, "Hello.exe")["OriginalFilename"] # => "Hello.exe"
    #--
    # SPDX-SnippetEnd
    #++
    def self.strings(identity, file_name)
      {
        "Comments" => identity.description,
        "CompanyName" => identity.publisher,
        "FileDescription" => identity.name,
        "InternalName" => identity.name,
        "LegalCopyright" => identity.copyright,
        "OriginalFilename" => file_name,
        "ProductName" => identity.name,
      }.compact
    end

    # The four numbers of a Windows version, FILEVERSION's and
    # VIProductVersion's, from +version+: its leading numbers, at most
    # four, padded with zeros. Raises Fledge::Error when it begins with no
    # number or a part is larger than MAX_PART.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::WindowsResources.numbers("1.2.3.pre.4") # => [1, 2, 3, 0]
    #--
    # SPDX-SnippetEnd
    #++
    def self.numbers(version)
      parts = version.split(".").take_while { |part| part.match?(/\A\d+\z/) }.first(4).map(&:to_i)
      raise Error, "the version #{version} does not begin with a number" if parts.empty?

      too_large = parts.find { |part| part > MAX_PART }
      raise Error, "the version #{version} has a part, #{too_large}, larger than Windows' version numbers hold (#{MAX_PART})" if too_large

      parts.fill(0, (parts.size)...4)
    end
  end
end
