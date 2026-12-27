# frozen_string_literal: true

require "rubygems"
require "tmpdir"
require "zlib"
require_relative "archive/members"
require_relative "command"
require_relative "error"
require_relative "platform"
require_relative "repeatable_tar_gz"
require_relative "deb/ar"
require_relative "deb/desktop"
require_relative "deb/preinst"
require_relative "deb/shell"
require_relative "deb/system_libraries"
require_relative "deb/tar"
require_relative "deb/tree"

module Fledge
  # A Linux app as a package Debian and Ubuntu install with +apt+ and
  # remove with +apt remove+: a <tt>.deb</tt>.
  #
  # Fledge writes the package itself, as deb(5) describes it, with no tool
  # of Debian's, as Tauri's bundler does, so that a computer of any system
  # writes it, and the same app makes the same bytes on each. It holds the
  # built app's folder in <tt>/usr/lib/PACKAGE</tt> (Debian Policy 9.1.1
  # lets a package keep a mixture of files in a subdirectory of +/usr/lib+),
  # what a person reaches the app by, and a +control+ file from what
  # <tt>fledge.kdl</tt> says. A windowed app has its desktop entry, with
  # the program's installed path as its +Exec+, in
  # <tt>/usr/share/applications</tt>, and its icons in
  # <tt>/usr/share/icons</tt>, where desktops look; a console app has a
  # link for each of its commands in <tt>/usr/bin</tt>. Removing the
  # package removes exactly those files.
  #
  # Use it through Fledge::Installers.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   Fledge::Deb.write(identity:, folder: "dist/My App-x86_64-linux", platform:, to: "dist/My App-x86_64-linux.deb")
  #   # => "dist/My App-x86_64-linux.deb"
  #--
  # SPDX-SnippetEnd
  #++
  module Deb
    # Debian's name for each platform's processor.
    ARCHITECTURES = { "x86_64-linux" => "amd64", "aarch64-linux" => "arm64" }.freeze

    # The layout of +app+'s package: Deb::Desktop for a windowed app, and
    # Deb::Shell for a console app, which raises Fledge::Error when no
    # package can have its commands.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Deb.layout(Fledge::App.at("examples/libui_app")).package # => "com.setdef.fledge.libuiapp"
    #--
    # SPDX-SnippetEnd
    #++
    def self.layout(app)
      app.identity.windowed? ? Desktop.new(identity: app.identity) : Shell.of(app)
    end

    # Writes the <tt>.deb</tt> of the app whose Fledge::Identity is
    # +identity+ and whose built folder is +folder+, laid out as +layout+
    # (Deb.layout) says, for +platform+, to +to+, and returns +to+. +glibc+ is the glibc the app needs
    # (NativeBuild::Floors.glibc), which the build read from its files
    # and recorded, so that a <tt>.deb</tt> made where no tool reads
    # them, by <tt>fledge build --from</tt>, says the same; the package
    # depends on it, so apt refuses an older Debian or Ubuntu, saying
    # why, rather than the app failing to load a file there.
    # +system_libraries+ are the libraries the
    # app's gems load from the distribution (Config::Linux), whose
    # packages the <tt>.deb</tt> depends on, and +system_typelibs+ the
    # typelibs they load, whose packages it depends on too (#typelib_packages),
    # and +deb_depends+ the relationships Config::Linux lists for what
    # the app's own Ruby opens, which it depends on as written, once each.
    # +license+ is the app's license
    # text, and +changelog+ the path of its changelog, or +nil+ for none
    # (#documents). +known+ is what the build knows of each file's mode and
    # each link (Fledge::Archive.pack), or +nil+ to ask the disk, which on
    # Windows keeps neither. When a gem needs a listed library and this
    # computer has no dpkg-shlibdeps, the package lacks the library's
    # package in +Depends+, and +log+ is told which libraries, and what to
    # write. When the computer is of another platform than +platform+,
    # +cross+, dpkg-shlibdeps may lack that platform's libraries, so one
    # that fails is told to +log+ too. Raises Fledge::Error when it fails
    # otherwise. +time+, in seconds since 1970, is the one time every part of
    # the package records.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Deb.write(identity:, folder: "dist/My App-x86_64-linux", platform:, to: "dist/My App-x86_64-linux.deb")
    #--
    # SPDX-SnippetEnd
    #++
    def self.write(identity:, folder:, platform:, to:, glibc:, system_libraries: [], system_typelibs: [], deb_depends: [], license: nil, changelog: nil, known: nil,
      log: nil, cross: false, time: RepeatableTarGz::TIME, layout: Desktop.new(identity:)
    )
      package = layout.package
      Dir.mktmpdir("fledge-deb") do |work|
        data = Tree.new(work, time:)
        lay_out(data, folder, known, layout)
        documents(data, package, license:, changelog:)
        libraries = SystemLibraries.new(folder:, package:, cpu: platform.cpu, listed: system_libraries)
        found = packages_of(libraries, File.join(work, "libraries"), log, cross:)
        depends = ["libc6 (>= #{glibc})", *found, *typelib_packages(system_typelibs), *deb_depends].uniq
        control = Tree.new(work, time:)
        control.file("control", control_file(identity, layout, ARCHITECTURES.fetch(platform.name), data.kibibytes, depends))
        layout.control_scripts.each { |name, script| control.file(name, script, mode: 0o755) }
        write_archive(to, work, control:, data:, time:)
      end
      to
    end

    # The packages +libraries+ (SystemLibraries) come from, or none, having
    # told +log+ which libraries they are, when this computer has no
    # dpkg-shlibdeps to say, or, with +cross+, one that can't.
    private_class_method def self.packages_of(libraries, work, log, cross:)
      libraries.packages(work)
    rescue Command::Missing
      unresolved(libraries, log, "this computer has no dpkg-shlibdeps to work them out.")
    rescue Error => e
      raise unless cross

      unresolved(libraries, log, "dpkg-shlibdeps couldn't work them out on this computer: #{e.message}\n")
    end

    # Tells +log+ that +libraries+' packages are missing from +Depends+,
    # +why+, and what to write, and returns none.
    private_class_method def self.unresolved(libraries, log, why)
      log&.puts "fledge build: warning: the .deb's Depends lacks the packages of #{libraries.unresolved.join(', ')}, since #{why} " \
        "Name each one's package in deb-depends, in fledge.kdl's linux node, such as linux { deb-depends \"libgtk-3-0\" }, " \
        "or build on Debian or Ubuntu with dpkg-dev installed."
      [] # : Array[String]
    end

    # Writes the ar archive of deb(5): the format's version, then the tars
    # of the control file and of what the package installs.
    private_class_method def self.write_archive(to, work, control:, data:, time:)
      version = File.join(work, "debian-binary")
      File.binwrite(version, "2.0\n")
      tars = { "control.tar.gz" => control, "data.tar.gz" => data }.to_h do |name, tree|
        path = File.join(work, name)
        Tar.new(path, time:).write(tree.members)
        [name, path]
      end
      Ar.write(to, { "debian-binary" => version, **tars }, time:)
    end

    # The package's name: the app's identifier in lower case, which Debian
    # Policy 5.6.7 allows (letters, digits, plus, minus, and full stops)
    # and which no distribution's package shares with an app's by chance.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Deb.package_name(identity) # => "com.example.myapp"
    #--
    # SPDX-SnippetEnd
    #++
    def self.package_name(identity)
      identity.identifier.to_s.downcase
    end

    # +version+ as Debian Policy 5.6.12 spells an upstream version: a
    # pre-release keeps the spelling it has in +version+, after a tilde,
    # which sorts before the release, as <tt>1.2.3~beta.1</tt> sorts before
    # <tt>1.2.3</tt>. A hyphen and a dot both begin it, so
    # <tt>1.2.3-beta.1</tt> and <tt>1.2.3.beta.1</tt> give the same. A hyphen
    # before a digit is RubyGems' own prerelease, so <tt>1.2.3-1</tt> gives
    # <tt>1.2.3~pre.1</tt>.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Deb.version("1.2.3-beta.1") # => "1.2.3~beta.1"
    #--
    # SPDX-SnippetEnd
    #++
    def self.version(version)
      release, pre = version.split("-", 2)
      spelled = pre&.match?(/\A[A-Za-z]/) ? "#{release}.#{pre.tr('-', '.')}" : version
      Gem::Version.new(spelled).to_s.sub(/\.(?=[A-Za-z])/, "~")
    end

    # Puts the app's folder +folder+ into +tree+, each file where +layout+
    # places it, and then what a person reaches the app by.
    private_class_method def self.lay_out(tree, folder, known, layout) # :nodoc:
      top = File.basename(folder).dup.force_encoding(Encoding::UTF_8)
      Archive::Members.new(folder, known:).to_a.each do |member|
        path = layout.place((member.name == top) ? "" : member.name.delete_prefix("#{top}/"))
        tree.put(path, member) if path
      end
      layout.add(tree)
    end

    # Puts <tt>/usr/share/doc/PACKAGE</tt> into +tree+: +license+, the app's
    # license text, as +copyright+, uncompressed, as Debian Policy 12.5 asks
    # of that file, and the file at +changelog+ as <tt>changelog.gz</tt>, the
    # name 12.7 gives the changelog of a package with no separate upstream.
    # Nothing when both are +nil+.
    private_class_method def self.documents(tree, package, license:, changelog:)
      doc = "usr/share/doc/#{package}"
      tree.file("#{doc}/copyright", license) if license
      tree.file("#{doc}/changelog.gz", gzip(File.binread(changelog))) if changelog
    end

    # +bytes+ compressed as <tt>gzip -9 -n</tt> compresses them, which 12.7
    # asks for: the best compression, and in the header neither a name nor a
    # time, on Unix (RFC 1952), so that the same changelog makes the same
    # bytes.
    private_class_method def self.gzip(bytes)
      compressed = Zlib.gzip(bytes, level: Zlib::BEST_COMPRESSION)
      compressed[4, 4] = "\0\0\0\0".b
      compressed.setbyte(9, 3)
      compressed
    end

    # The +control+ file: Debian Policy 5.3's mandatory fields and
    # priority and section; the app's description, or else its name, for
    # its synopsis, and its long description after it (Policy 5.6.13);
    # its homepage, when it has one (5.6.23); its publisher, or its
    # name, for its maintainer, since <tt>fledge.kdl</tt> has no
    # address; and the fields of its layout. +Depends+ is +depends+:
    # the glibc the app needs, so apt refuses an older Debian or Ubuntu,
    # saying why, and the packages of the libraries the gems load from
    # the distribution.
    private_class_method def self.control_file(identity, layout, architecture, size, depends)
      homepage = identity.homepage
      fields = [
        "Package: #{layout.package}",
        "Version: #{version(identity.version)}",
        "Architecture: #{architecture}",
        "Maintainer: #{line(identity.publisher || identity.name)}",
        "Installed-Size: #{size}",
        "Depends: #{depends.join(', ')}",
        "Section: misc",
        "Priority: optional",
      ]
      fields << "Homepage: #{homepage}" if homepage
      fields.concat(layout.control_fields)
      fields << "Description: #{line(identity.description || identity.name)}"
      "#{fields.join("\n")}\n#{extended(identity.long_description)}"
    end

    # The extended description's lines, from +text+, as Debian Policy
    # 5.6.13 writes them: each line after one space, and an empty line as
    # a space and a full stop. Nothing for +nil+.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Deb.extended("One.\n\nTwo.\n") # => " One.\n .\n Two.\n"
    #--
    # SPDX-SnippetEnd
    #++
    def self.extended(text)
      return "" unless text

      text.strip.lines(chomp: true).map { |each| each.strip.empty? ? " .\n" : " #{each.rstrip.tr("\t", ' ')}\n" }.join
    end

    # The packages of +typelibs+, each a namespace and its version as
    # libgirepository names it (Config::Linux::TYPELIB), as Debian's
    # GObject introspection mini-policy names them: +gir1.2-+, the
    # namespace in lower case with a hyphen for each underscore, and the
    # version. A package that holds several typelibs provides that name
    # for each, as gir1.2-gtk-4.0 provides gir1.2-gdk-4.0 and
    # gir1.2-glib-2.0 provides gir1.2-gobject-2.0, so apt installs the
    # package that holds the typelib.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Deb.typelib_packages(["Gtk-4.0", "GdkPixbuf-2.0"]) # => ["gir1.2-gtk-4.0", "gir1.2-gdkpixbuf-2.0"]
    #--
    # SPDX-SnippetEnd
    #++
    def self.typelib_packages(typelibs)
      typelibs.map { |typelib| "gir1.2-#{typelib.downcase.tr('_', '-')}" }.uniq
    end

    # +text+ on one line, as a control field holds it.
    private_class_method def self.line(text)
      text.gsub(/\s+/, " ").strip
    end
  end
end
