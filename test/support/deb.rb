# frozen_string_literal: true

require_relative "deb_reading"

# What the tests of Fledge::Deb share (test/deb_test.rb and
# test/integration/deb_dependencies_test.rb): the folder fledge build
# leaves for a windowed app on Linux, the .deb Fledge::Deb writes of it,
# and a reading of it back (test/support/deb_reading.rb).
# test/integration/deb_dpkg_test.rb has dpkg read one.
module DebHelpers
  X86 = Fledge::Platform.find("x86_64-linux")
  ARM = Fledge::Platform.find("aarch64-linux")

  include DebReading

  def identity(icon: nil, version: "1.2.3", publisher: "Example, Inc.", identifier: "com.example.MyApp", **about)
    Fledge::Identity.new(name: "My App", kind: "windowed", identifier:, version:, publisher:, copyright: nil, icon:,
      description: nil, long_description: nil, homepage: nil, file_associations: [], **about)
  end

  # Writes the folder fledge build leaves for a windowed app on Linux, and
  # returns it with what the build knows of it: the program, a runtime
  # file, a link that only the record holds, as on Windows, the notices,
  # and, with an icon, the desktop entry and the hicolor icons, as
  # Fledge::DesktopEntry writes them; and each of +added+, more entries.
  def folder(dir, identity, added = [])
    folder = File.join(dir, "My App-x86_64-linux")
    entries = [
      Fledge::Entry.file("My App", "#!/bin/sh\n", mode: 0o755),
      Fledge::Entry.file("ruby/bin/ruby", "ruby", mode: 0o755),
      Fledge::Entry.file("notices/NOTICES.txt", "notices\n"),
      Fledge::Entry.symlink("ruby/ruby", "bin/ruby"),
      *Fledge::DesktopEntry.new(identity).entries,
      *added,
    ]
    entries.reject { |entry| entry.type == :symlink }.each { |entry| entry.write_into(folder) }
    [folder, entries.to_h { |entry| [entry.path, entry] }]
  end

  # The .deb of the app in #folder, with the compiled file at
  # +extension+ as a gem's <tt>lib/wrapper.so</tt>, and each of +files+,
  # by its name, beside it, and each Fledge::Entry of +shipped+ elsewhere
  # in the app, as the runtime's <tt>lib/libruby.so.4.1.0</tt> is, for an app that
  # needs +glibc+, or else the glibc read from those files, as
  # Fledge::Assembly reads it for an app on +platform+'s default runtime,
  # or with +opt_in+ its opt-in one.
  def build(dir, identity: self.identity, platform: X86, system_libraries: [], system_typelibs: [], deb_depends: [], extension: nil, files: {},
    shipped: [], glibc: nil, opt_in: false, log: nil, cross: false, **dating
  )
    gem = "lib/ruby/gems/4.0.0/gems/wrapper-1.0.0/lib"
    added = files.map { |name, content| Fledge::Entry.file("#{gem}/#{name}", content) }
    added << Fledge::Entry.file("#{gem}/wrapper.so", File.binread(extension)) if extension
    folder, known = folder(dir, identity, [*shipped, *added])
    shipped.select { |entry| entry.type == :symlink }.each { |entry| entry.write_into(folder) } unless Gem.win_platform?
    glibc ||= Fledge::NativeBuild::Floors.glibc(added, platform, floor: platform.linux_floor(opt_in:).glibc)
    Fledge::Deb.write(identity:, folder:, known:, platform:, to: File.join(dir, "My App-#{platform.name}.deb"), glibc:, system_libraries:,
      system_typelibs:, deb_depends:, log:, cross:, **dating)
  end
end
