# frozen_string_literal: true

require "open3"

# What the tests of Fledge::Deb share (test/deb_test.rb and
# test/integration/deb_dependencies_test.rb): the folder fledge build
# leaves for a windowed app on Linux, the .deb dpkg-deb builds of it, and
# dpkg-deb's reading of it back. Without dpkg-deb the tests that need it
# skip, unless FLEDGE_REQUIRE_DPKG_DEB is set, as CI sets it on Linux.
module DebHelpers
  X86 = Fledge::Platform.find("x86_64-linux")
  ARM = Fledge::Platform.find("aarch64-linux")

  def need_dpkg_deb
    return if system("dpkg-deb", "--version", out: File::NULL, err: File::NULL)

    message = "a .deb is built with dpkg-deb, from Debian's dpkg"
    ENV["FLEDGE_REQUIRE_DPKG_DEB"] ? flunk(message) : skip(message)
  end

  def identity(icon: nil, version: "1.2.3", publisher: "Example, Inc.", identifier: "com.example.MyApp", **about)
    Fledge::Identity.new(name: "My App", kind: "windowed", identifier:, version:, publisher:, copyright: nil, icon:,
      description: nil, long_description: nil, homepage: nil, file_associations: [], **about)
  end

  # Writes the folder fledge build leaves for a windowed app on Linux:
  # the program, a runtime file, a link, the notices, and, with an icon,
  # the desktop entry and the hicolor icons, as Fledge::DesktopEntry
  # writes them.
  def folder(dir, identity)
    folder = File.join(dir, "My App-x86_64-linux")
    Fledge::Entry.file("My App", "#!/bin/sh\n", mode: 0o755).write_into(folder)
    Fledge::Entry.file("ruby/bin/ruby", "ruby", mode: 0o755).write_into(folder)
    Fledge::Entry.file("notices/NOTICES.txt", "notices\n").write_into(folder)
    File.symlink("bin/ruby", File.join(folder, "ruby/ruby"))
    Fledge::DesktopEntry.new(identity).entries.each { |entry| entry.write_into(folder) }
    folder
  end

  # The .deb of the app in #folder, with the compiled file at
  # +extension+ as a gem's <tt>lib/wrapper.so</tt>, and each of +files+,
  # by its name, beside it, and each Fledge::Entry of +shipped+ elsewhere
  # in the app, as the runtime's <tt>lib/libruby.so.4.1.0</tt> is, for an app that
  # needs +glibc+, or else the glibc read from those files, as
  # Fledge::Assembly reads it for an app on +platform+'s default runtime,
  # or with +opt_in+ its opt-in one.
  def build(dir, identity: self.identity, platform: X86, system_libraries: [], system_typelibs: [], deb_depends: [], extension: nil, files: {},
    shipped: [], glibc: nil, opt_in: false
  )
    folder = folder(dir, identity)
    shipped.each { |entry| entry.write_into(folder) }
    gem = "lib/ruby/gems/4.0.0/gems/wrapper-1.0.0/lib"
    if extension
      path = File.join(folder, gem, "wrapper.so")
      FileUtils.mkdir_p(File.dirname(path))
      FileUtils.cp(extension, path)
    end
    added = files.map { |name, content| Fledge::Entry.file("#{gem}/#{name}", content) }
    added.each { |entry| entry.write_into(folder) }
    added << Fledge::Entry.file("#{gem}/wrapper.so", File.binread(extension)) if extension
    glibc ||= Fledge::NativeBuild::Floors.glibc(added, platform, floor: platform.linux_floor(opt_in:).glibc)
    Fledge::Deb.write(identity:, folder:, platform:, to: File.join(dir, "My App-#{platform.name}.deb"), glibc:, system_libraries:, system_typelibs:, deb_depends:)
  end

  def field(deb, name)
    out, status = Open3.capture2e("dpkg-deb", "--field", deb, name)
    assert_predicate status, :success?, out
    out.strip
  end

  def contents(deb)
    out, status = Open3.capture2e("dpkg-deb", "--contents", deb)
    assert_predicate status, :success?, out
    out
  end
end
