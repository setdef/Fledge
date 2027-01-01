# frozen_string_literal: true

require_relative "app_image"
require_relative "config"
require_relative "deb"
require_relative "dmg"
require_relative "linux_package"
require_relative "msix"
require_relative "nsis"
require_relative "repeatable_tar_gz"
require_relative "rpm"
require_relative "signing"

module Fledge
  # Which installers <tt>fledge build</tt> writes for an app, and where.
  #
  # Tauri's bundler builds, by default, every installer the platform it
  # builds for has (<tt>bundle.targets: "all"</tt>), and so does Fledge:
  # a windowed app gets, beside each archive, a disk image for
  # macOS, an NSIS setup program for Windows, and an AppImage for Linux,
  # and a <tt>.deb</tt> for Debian and Ubuntu when <tt>fledge.kdl</tt> asks
  # for one, an <tt>.rpm</tt> for Fedora and Red Hat Enterprise Linux
  # likewise, and
  # an MSIX package for Windows, which the Microsoft Store takes, when it
  # asks for that, since it needs a publisher only the developer can name,
  # unless <tt>fledge.kdl</tt>
  # lists the ones it wants under +installers+, or none
  # (<tt>installers: []</tt>). A console app gets only the <tt>.deb</tt>
  # and the <tt>.rpm</tt>, when it asks: a terminal tool is installed by putting its program on a
  # +PATH+, which a disk image's drag, a Start menu shortcut, and an
  # AppImage all leave undone, and which a package's link in
  # <tt>/usr/bin</tt> does.
  #
  # This module chooses each target's installers and writes each one
  # from the built app's folder (Fledge::Dmg, Fledge::Nsis,
  # Fledge::AppImage, Fledge::Deb, Fledge::Rpm, Fledge::Msix), named after the archive: <tt>NAME-PLATFORM.dmg</tt>,
  # <tt>NAME-PLATFORM-setup.exe</tt> (as Tauri ends an NSIS installer's
  # name), <tt>NAME-PLATFORM.AppImage</tt>, <tt>NAME-PLATFORM.deb</tt>,
  # <tt>NAME-PLATFORM.rpm</tt>, and <tt>NAME-PLATFORM.msix</tt>.
  #
  # Use it through Fledge::Assembly and <tt>fledge build</tt>.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   app = Fledge::App.at("examples/libui_app")
  #   Fledge::Installers.formats(app, Fledge::Platform.find("x64-mingw-ucrt")) # => ["nsis"]
  #   Fledge::Installers.file_name("nsis", "Focus Timer-x64-mingw-ucrt")     # => "Focus Timer-x64-mingw-ucrt-setup.exe"
  #--
  # SPDX-SnippetEnd
  #++
  module Installers
    # The operating system each installer is for.
    OS = { "dmg" => "darwin", "nsis" => "windows", "appimage" => "linux", "deb" => "linux", "rpm" => "linux", "msix" => "windows" }.freeze

    # What follows an archive's base name in each installer's name.
    SUFFIX = { "dmg" => ".dmg", "nsis" => "-setup.exe", "appimage" => ".AppImage", "deb" => ".deb", "rpm" => ".rpm", "msix" => ".msix" }.freeze

    # The packages of distributions with glibc, each with what it calls the
    # processors that Fledge has a runtime for.
    PACKAGES = { "deb" => Deb::ARCHITECTURES, "rpm" => Rpm::ARCHITECTURES }.freeze

    # The installers +app+ gets for +platform+: those its
    # <tt>fledge.kdl</tt> lists, or Config::DEFAULT_INSTALLERS, with
    # Config::OPT_IN_INSTALLERS when the build is on an opt-in runtime,
    # for a windowed app, and for a console app those of
    # Config::CONSOLE_INSTALLERS it lists, that are for the platform's
    # operating system. A
    # +deb+ or +rpm+ is for distributions with glibc, so a musl platform
    # gets neither, as a Mac gets no setup program from the same list.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Installers.formats(Fledge::App.at("examples/hello"), Fledge::Platform.local) # => []
    #--
    # SPDX-SnippetEnd
    #++
    def self.formats(app, platform)
      asked(app, platform).select do |format|
        architectures = PACKAGES[format]
        OS.fetch(format) == platform.os && (architectures.nil? || architectures.key?(platform.name))
      end
    end

    # Raises Fledge::Error unless +app+'s build for +platform+ can write
    # every installer its <tt>fledge.kdl</tt> lists for the platform:
    # one of Config::OPT_IN_INSTALLERS needs the opt-in runtime, so the
    # error says which line opts in, and a console app's package
    # needs commands it can have (LinuxPackage.layout). It is for a build to
    # ask before it writes anything.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl: installers appimage
    #   Fledge::Installers.check(app, Fledge::Platform.find("x86_64-linux")) # raises Fledge::Error
    #--
    # SPDX-SnippetEnd
    #++
    def self.check(app, platform)
      formats = formats(app, platform)
      LinuxPackage.layout(app) if formats.intersect?(PACKAGES.keys)
      check_opt_in(app, formats)
    end

    private_class_method def self.check_opt_in(app, formats) # :nodoc:
      needing = formats & Config::OPT_IN_INSTALLERS
      return if app.config.opt_in_components? || needing.empty?

      raise Error, "#{File.join(app.root, Config::FILE)}: installers has #{needing.join(', ')}, which only a build on the opt-in runtime writes, " \
        "since AppImage's runtime links libfuse, which is under the LGPL-2.1.\n" \
        "To build on the opt-in runtime, write #{Config::AdditionalLicenseObligations::EXAMPLE} at the top level of fledge.kdl. " \
        "Otherwise, take #{needing.join(', ')} out of installers."
    end

    # The installers +app+ asks for: for a windowed app those it lists, or
    # else the defaults for +platform+; for a console app only those it
    # lists that it can have.
    private_class_method def self.asked(app, platform) # :nodoc:
      listed = app.config.installers
      return (listed || []) & Config::CONSOLE_INSTALLERS unless app.identity.windowed?

      listed || defaults(app.config, platform)
    end

    # The installers a windowed app gets for +platform+ when its
    # <tt>fledge.kdl</tt> lists none.
    private_class_method def self.defaults(config, platform)
      config.opt_in_components? ? Config::DEFAULT_INSTALLERS + Config::OPT_IN_INSTALLERS : Config::DEFAULT_INSTALLERS
    end

    # Where a person reads how to make an app smaller.
    SMALLER = "https://github.com/setdef/Fledge/blob/trunk/docs/how-to/smaller-apps.md"

    # The installers of +formats+ that the app in +folder+ is too large for,
    # each with what a person is told of it: a Windows setup program that
    # can't hold the files, by +capacity+ (Nsis::Capacity). +archive+ is the
    # path of the app's archive, which they can ship instead. It is for a
    # build to ask before it writes the installers, since makensis can work
    # for minutes before it fails, and can write a setup program that lacks
    # files.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Installers.too_large(["nsis"], folder: "dist/MyApp-x64-mingw-ucrt", archive: "dist/MyApp-x64-mingw-ucrt.zip") # => {}
    #--
    # SPDX-SnippetEnd
    #++
    def self.too_large(formats, folder:, archive:, capacity: Nsis::Capacity.new)
      return {} unless formats.include?("nsis")

      excess = capacity.excess(Nsis::Contents.new(folder))
      excess ? { "nsis" => unwritten_setup_program(folder, archive, capacity, excess) } : {}
    end

    private_class_method def self.unwritten_setup_program(folder, archive, capacity, excess)
      "fledge didn't write #{File.basename(file_name('nsis', folder))}, since the app is too large for a Windows setup program. " \
        "One can hold #{capacity} bytes, and #{excess}.\n" \
        "Ship #{File.basename(archive)}, or make the app smaller (#{SMALLER}). " \
        "To build without a setup program, write installers in fledge.kdl without nsis."
    end

    # The file name of the +format+ installer of the archive whose base
    # name is +base+.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Installers.file_name("dmg", "MyApp-arm64-darwin") # => "MyApp-arm64-darwin.dmg"
    #--
    # SPDX-SnippetEnd
    #++
    def self.file_name(format, base)
      "#{base}#{SUFFIX.fetch(format)}"
    end

    # Writes each installer of +formats+, by default every installer +app+
    # gets on +platform+ (Installers.formats), from its built folder
    # +folder+, and returns their paths.
    def self.write_all(app, platform, folder:, tools:, formats: self.formats(app, platform), signing: nil, glibc: nil, timestamped:, time: RepeatableTarGz::TIME, known: nil, log: nil, cross: false, makensis: nil)
      formats.map { |format| write(format, app:, folder:, platform:, tools:, makensis:, signing:, glibc:, timestamped:, time:, known:, log:, cross:) }
    end

    # Writes +app+'s +format+ installer from its built folder +folder+,
    # beside it, and returns its path.
    #
    # [platform] The Fledge::Platform the app is built for.
    # [tools] The runtime's tools folder, or +nil+ when it has none.
    # [makensis] The makensis that writes a setup program in place of the
    #            runtime's, which runs on Windows alone, or +nil+.
    # [signing] The signer that signs the installer (Fledge::Signing.for),
    #           or +nil+.
    # [glibc] The glibc the app needs (Assembly#glibc), which a
    #         <tt>.deb</tt> depends on, or +nil+ for another installer.
    # [known] What the build knows of each file's mode and each link
    #         (Fledge::Deb.write), or +nil+ to ask the disk.
    # [log] Where warnings go, or +nil+ for nowhere.
    # [cross] Whether the computer is of another platform than +platform+.
    # [time] The time, in seconds since 1970, that a <tt>.deb</tt> and an
    #        MSIX package record.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Installers.write("dmg", app:, folder: "dist/MyApp-arm64-darwin", platform:, tools: nil, timestamped: false)
    #   # => "dist/MyApp-arm64-darwin.dmg"
    #--
    # SPDX-SnippetEnd
    #++
    def self.write(format, app:, folder:, platform:, tools:, makensis: nil, signing: nil, glibc: nil, timestamped:, time: RepeatableTarGz::TIME, known: nil, log: nil, cross: false)
      to = file_name(format, folder)
      identity = app.identity
      case format
      when "dmg" then Dmg.write(File.join(folder, "#{identity.name}.app"), name: identity.name, to:, signing: (signing if signing.is_a?(MacSigning)))
      when "appimage" then AppImage.write(identity:, folder:, tools:, to:, timestamped:)
      when "deb" then deb(app, folder:, platform:, to:, glibc: glibc.to_s, known:, log:, cross:, time:)
      when "rpm" then rpm(app, folder:, platform:, to:, glibc: glibc.to_s, known:, log:, time:)
      when "msix" then Msix.new(identity:, windows: app.config.windows, folder:, platform:, to:, signing: windows_signer(signing), time:).write
      else nsis(app, identity:, folder:, platform:, to:, signing:).write(tools, makensis:)
      end
    end

    # +app+'s setup program, compressed as its runtime allows: with LZMA
    # only on an opt-in runtime (Nsis::OPT_IN_COMPRESSOR).
    private_class_method def self.nsis(app, identity:, folder:, platform:, to:, signing:)
      compressor = app.config.opt_in_components? ? Nsis::OPT_IN_COMPRESSOR : Nsis::COMPRESSOR
      Nsis.new(identity:, folder:, platform:, to:, compressor:, signing: windows_signer(signing), license: license(app))
    end

    # The signer among +signing+ that signs a Windows installer: none for
    # a Mac's.
    private_class_method def self.windows_signer(signing)
      signing.is_a?(MacSigning) ? nil : signing
    end

    # Writes +app+'s <tt>.deb</tt>, with its license text and changelog.
    private_class_method def self.deb(app, folder:, platform:, to:, glibc:, known:, log:, cross:, time:)
      changelog = app.config.linux&.deb_changelog
      Deb.write(identity: app.identity, layout: LinuxPackage.layout(app), folder:, platform:, to:, glibc:, system_libraries: app.config.system_libraries(platform.libraries),
        system_typelibs: app.config.system_typelibs(platform.os), deb_depends: app.config.deb_depends(platform.os), license: license(app), changelog: changelog && project_file(app, changelog, "linux: deb-changelog"),
        known:, log:, cross:, time:)
    end

    # Writes +app+'s <tt>.rpm</tt>, with its license text.
    private_class_method def self.rpm(app, folder:, platform:, to:, glibc:, known:, log:, time:)
      config = app.config
      Rpm.write(identity: app.identity, layout: LinuxPackage.layout(app), folder:, platform:, to:, glibc:, system_libraries: config.system_libraries(platform.libraries),
        system_typelibs: config.system_typelibs(platform.os), rpm_depends: config.rpm_depends(platform.os), license: license(app), known:, log:, time:)
    end

    # The text of +app+'s <tt>license-file</tt>, or +nil+ when it names
    # none. Raises Fledge::Error when it is missing or not UTF-8, which a
    # <tt>.deb</tt>'s copyright file must be (Debian Policy 12.5).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Installers.license(Fledge::App.at("examples/libui_app")).lines.first # => "MIT No Attribution\n"
    #--
    # SPDX-SnippetEnd
    #++
    def self.license(app)
      name = app.config.license_file
      return nil unless name

      text = File.binread(project_file(app, name, "license-file")).force_encoding(Encoding::UTF_8).delete_prefix(Nsis::BOM)
      raise Error, "#{File.join(app.root, Config::FILE)}: license-file names #{name}, which is not UTF-8 text. Save it as UTF-8." unless text.valid_encoding?

      text
    end

    # The path of the file +name+ in +app+'s project, which +key+ of its
    # <tt>fledge.kdl</tt> names. Raises Fledge::Error when it is no file.
    private_class_method def self.project_file(app, name, key)
      path = File.join(app.root, name)
      return path if File.file?(path)

      raise Error, "#{File.join(app.root, Config::FILE)}: #{key} names #{name}, which is not a file in #{app.root}"
    end
  end
end
