# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/git_repos"
require_relative "support/binaries"

# What a path gem inside the project ships (Fledge::AppGems): the project
# holds its folder, so what git ignores there stays out of the app, less
# what the gem's compiled files load.
class AppGemsTest < Minitest::Test
  LINUX = Fledge::Platform.find("x86_64-linux")

  # A Fledge::IgnoredFiles whose answer is +paths+.
  Ignored = Struct.new(:paths) do
    def holder(path) = paths.find { |name| path == name || path.start_with?("#{name}/") }
  end

  # A Fledge::Bundle that locks +gem+ alone, and a Fledge::NativeBuild
  # with nothing to compile.
  Locked = Struct.new(:gem) do
    def gems_for(*, **) = [gem]
    def project_gems = [gem]
    def bundler_for(*, **) = nil
    def app_files(**) = {}
    def build_args(_name) = []
    def notes = []
  end

  # A Fledge::Bundle whose +gem+ comes from a folder of the project and has
  # no extension or executable, so that it gives Fledge nothing to build
  # or write: #gems_for leaves it out, and #project_gems has it.
  Plain = Struct.new(:gem) do
    def gems_for(*, **) = []
    def project_gems = [gem]
    def bundler_for(*, **) = nil
    def app_files(**) = {}
    def build_args(_name) = []
    def notes = []
  end
  # A compiler for gems with no extension, which hands them back as they are.
  # Its computer is x86_64 Linux whichever one runs the test, since what a
  # phone's project compiles depends on it, and the Android NDK has no
  # compilers for ARM64 Windows.
  Nothing = Object.new
  def Nothing.call(packages, build_args:) = packages
  def Nothing.platform = LINUX

  # A Fledge::NativeBuild whose build wrote +built+ (entries, by path in
  # the gem's folder) into each gem.
  Building = Struct.new(:built) do
    def call(packages, **)
      packages.to_h do |gem, package|
        [gem, Fledge::CompiledGem.new(package:, built:, extensions: [], extension_dir: "extensions/x", build_args: [], problems: [])]
      end
    end
  end

  def setup
    @dir = Dir.mktmpdir
    @root = File.join(@dir, "app")
    write("main.rb", "")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def write(path, content)
    full = File.join(@root, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.binwrite(full, content)
  end

  # The gem greeter in +folder+ of the project, whose lib/greeter.so needs
  # +needed+.
  def greeter(folder, needed)
    top = (folder == ".") ? "" : "#{folder}/"
    write("#{top}greeter.gemspec", "Gem::Specification.new { |s| s.name = 'greeter'; s.version = '1.0'; s.summary = 'x'; s.authors = ['x']; s.files = ['lib/greeter.so'] }\n")
    write("#{top}lib/greeter.so", Binaries.elf(needed:))
    Fledge::PathGem.new(name: "greeter", version: "1.0", folder: File.expand_path(folder, @root), app_path: folder, glob: "{,*,*/*}.gemspec", inside: true)
  end

  def gems(gem, *ignored, compiler: Nothing, bundle: Locked, skip: [], disk: Fledge::Disk.new, config: Fledge::Config.none, **)
    app = Fledge::App.new(root: @root, name: "App", gemfile: nil, config:, programs: [])
    @project = Fledge::ProjectFiles.new(app, ignored: Ignored.new(ignored), skip:)
    project = @project
    Fledge::AppGems.new(app:, bundle: bundle.new(gem), fetcher: nil, checkouts: nil, compiler:, project:, disk:, **)
  end

  # The run paths of the ELF file +content+.
  def run_paths(content)
    Fledge::Binary.parse({ "file" => content }).fetch("file").rpaths
  end

  def contents = Fledge::RuntimeContents.read(FakeRuntime.write(@dir, LINUX))

  def test_the_app_needs_the_ignored_libraries_a_gem_in_the_project_loads
    ["gems/greeter", "."].each do |folder|
      FileUtils.rm_rf(File.join(@root, "gems"))
      gem = greeter(folder, %w[libc.so.6 libxml2.so.2])
      top = (folder == ".") ? "" : "#{folder}/"
      write("#{top}tmp/lib/libxml2.so.2", Binaries.elf(needed: ["libc.so.6"]))
      write("#{top}tmp/lib/libunloaded.so.1", Binaries.elf(needed: ["libc.so.6"]))
      gems = gems(gem, "#{top}tmp")

      assert_empty gems.needs
      assert_empty gems.for(LINUX, runtime: contents)
      assert_equal ["#{top}tmp/lib/libxml2.so.2"], gems.needs
    end
  end

  # A Fledge::AppAround whose app ships the DLLs in the folder +dlls+.
  Around = Struct.new(:dlls)

  # The computer has another msvcp140.dll than the app that Fledge is in.
  def test_microsofts_dlls_come_from_the_app_around_when_the_project_asks_for_them
    folder = File.join(@dir, "engine/ruby/bin")
    system32 = File.join(@dir, "System32")
    [folder, system32].each { |path| FileUtils.mkdir_p(path) }
    File.binwrite(File.join(folder, "msvcp140.dll"), Binaries.pe(needed: %w[MSVCP140.dll KERNEL32.dll]))
    File.binwrite(File.join(system32, "msvcp140.dll"), "the computer's")
    gem = greeter("gems/greeter", ["libc.so.6"])
    write("gems/greeter/lib/greeter.so", Binaries.pe(needed: %w[MSVCP140.dll KERNEL32.dll]))
    windows = Fledge::Platform.find("x64-mingw-ucrt")
    contents = Fledge::RuntimeContents.read(FakeRuntime.write(@dir, windows))
    File.write(File.join(@dir, "fledge.kdl"), "accept-additional-license-obligations { visual-c-runtime }\n")

    asking = gems(gem, config: Fledge::Config.load(@dir), system32:, around: Around.new(folder))
    asking.for(windows, runtime: contents)
    assert_equal({ "msvcp140.dll" => File.join(folder, "msvcp140.dll") }, asking.shipped_dlls)

    error = assert_raises(Fledge::GemError) { gems(gem, system32:, around: Around.new(folder)).for(windows, runtime: contents) }
    assert_includes error.message, "Write accept-additional-license-obligations { visual-c-runtime } in fledge.kdl"
  end

  # The developer learns which of a gem's files the app doesn't get.
  def test_the_notes_say_what_git_ignores_of_a_gem_outside_the_project
    folder = File.join(@dir, "greeter")
    FileUtils.mkdir_p([File.join(folder, "lib"), File.join(folder, "tmp")])
    File.write(File.join(folder, "greeter.gemspec"),
      "Gem::Specification.new { |s| s.name = 'greeter'; s.version = '1.0'; s.summary = 'x'; s.authors = ['x']; s.files = ['lib/greeter.rb'] }\n")
    File.write(File.join(folder, "lib/greeter.rb"), "")
    File.write(File.join(folder, ".gitignore"), "tmp/\n")
    File.write(File.join(folder, "tmp/data"), "x")
    gems = gems(Fledge::PathGem.new(name: "greeter", version: "1.0", folder:, app_path: "vendor/cache/greeter", glob: "{,*,*/*}.gemspec", inside: false))

    gems.for(LINUX, runtime: contents)

    assert_equal ["Leaving out of greeter 1.0 what git ignores: tmp/. If the gem needs one, list it in its gemspec's files. What its compiled files load ships already"],
      gems.notes
  end

  # On Windows, whose disk keeps no executable bit, a path gem from
  # outside the project ships what git records of its files.
  def test_a_gem_outside_the_project_ships_with_the_modes_git_records
    folder = File.join(@dir, "greeter")
    FileUtils.mkdir_p([File.join(folder, "lib"), File.join(folder, "exe")])
    File.write(File.join(folder, "greeter.gemspec"),
      "Gem::Specification.new { |s| s.name = 'greeter'; s.version = '1.0'; s.summary = 'x'; s.authors = ['x']; s.files = ['lib/greeter.rb', 'exe/run'] }\n")
    File.write(File.join(folder, "lib/greeter.rb"), "")
    File.write(File.join(folder, "exe/run"), "#!/bin/sh\n")
    FakeRepo.git(folder, "init", "--quiet")
    FakeRepo.git(folder, "add", ".")
    FakeRepo.git(folder, "update-index", "--chmod=+x", "exe/run")
    gem = Fledge::PathGem.new(name: "greeter", version: "1.0", folder:, app_path: "vendor/cache/greeter", glob: "{,*,*/*}.gemspec", inside: false)

    entries = gems(gem, disk: Fledge::Disk::FromGit.new).for(LINUX, runtime: contents)

    assert_equal 0o755, entries.find { |entry| entry.path.end_with?("greeter/exe/run") }.mode
  end

  # A compiled file the developer's Ruby made, say, which the app never
  # gets, is no reason to refuse the gem, and provides it no library.
  def test_an_ignored_compiled_file_of_a_gem_in_the_project_is_not_judged
    gem = greeter("gems/greeter", ["libm.so.6"])
    write("gems/greeter/lib/stale.so", Binaries.elf(needed: %w[libc.so.6 libxml2.so.2]))

    assert_empty gems(gem, "gems/greeter/lib/stale.so").for(LINUX, runtime: contents)
    error = assert_raises(Fledge::Error) { gems(gem).for(LINUX, runtime: contents) }
    assert_includes error.message, "lib/stale.so needs libxml2.so.2"
  end

  # The run paths of the computer that built a file would go to every
  # computer the app goes to, whatever folder of the project the gem is
  # in, and whether the developer or the build compiled the file.
  def test_the_compiled_files_of_a_gem_in_the_project_ship_with_only_the_run_paths_relative_to_them
    gem = greeter("gems/greeter", %w[libc.so.6])
    write("gems/greeter/lib/greeter.so", Binaries.elf(needed: %w[libc.so.6], runpath: "/opt/xml/lib:${ORIGIN}/../lib"))
    write("gems/greeter/test/fixture.so", Binaries.elf(needed: %w[libc.so.6], rpath: "/opt/xml/lib:$ORIGIN/../lib"))
    write("lib/own.so", Binaries.elf(needed: %w[libc.so.6], runpath: "/opt/xml/lib"))
    gems = gems(gem)

    assert_empty gems.for(LINUX, runtime: contents)

    files = gems.replacements
    assert_equal ["${ORIGIN}/../lib"], run_paths(files.fetch("gems/greeter/lib/greeter.so"))
    assert_equal ["$ORIGIN/../lib"], run_paths(files.fetch("gems/greeter/test/fixture.so"))
    refute_includes files.keys, "lib/own.so", "the project's own files ship as the developer has them"
  end

  def test_the_files_a_build_wrote_into_a_gem_in_the_project_ship_with_only_the_run_paths_relative_to_them
    extended = greeter("gems/greeter", %w[libc.so.6])
    write("gems/greeter/greeter.gemspec", "Gem::Specification.new { |s| s.name = 'greeter'; s.version = '1.0'; s.summary = 'x'; s.authors = ['x']; s.extensions = ['ext/extconf.rb'] }\n")
    built = [Fledge::Entry.file("lib/greeter/native.so", Binaries.elf(needed: %w[libc.so.6], runpath: "/opt/xml/lib:${ORIGIN}/../lib"))]
    gems = gems(extended, compiler: Building.new(built))

    assert_empty gems.for(LINUX, runtime: contents)

    assert_equal ["${ORIGIN}/../lib"], run_paths(gems.app_files.fetch("gems/greeter/lib/greeter/native.so"))
  end

  def test_a_library_the_app_needs_from_a_gem_in_the_project_ships_with_only_the_run_paths_relative_to_it
    gem = greeter("gems/greeter", %w[libc.so.6 libxml2.so.2])
    write("gems/greeter/tmp/lib/libxml2.so.2", Binaries.elf(needed: %w[libc.so.6], runpath: "/opt/xml/lib"))
    gems = gems(gem, "gems/greeter/tmp")

    assert_empty gems.for(LINUX, runtime: contents)

    assert_equal ["gems/greeter/tmp/lib/libxml2.so.2"], gems.needs
    assert_equal ["$ORIGIN"], run_paths(gems.app_files.fetch("gems/greeter/tmp/lib/libxml2.so.2"))
  end

  # A phone's gems pass through no cleaning, and its project is
  # compiled for the phone, so a compiled file of this computer's format
  # in a gem of the project is no concern of the app's.
  def test_a_gem_in_the_project_ships_to_a_phone_with_the_project_as_it_is
    gem = greeter("gems/greeter", %w[libc.so.6])
    write("gems/greeter/lib/greeter.so", Binaries.elf(needed: %w[libc.so.6], runpath: "/opt/xml/lib"))
    android = Fledge::MobilePlatform.find("android")
    gems = gems(gem)

    gems.for(android, runtime: Fledge::RuntimeContents.read(FakeRuntime.write(@dir, android)))

    assert_empty gems.app_files
  end

  # A gem in the project with nothing to build ships with the project's
  # files, but an extension may require it while it compiles for a phone.
  def test_an_extension_for_a_phone_is_given_the_gem_in_the_project_that_it_needs
    write("gems/hasher/hasher.gemspec", "Gem::Specification.new { |s| s.name = 'hasher'; s.version = '1.0'; s.summary = 'x'; s.authors = ['x']; " \
      "s.extensions = ['ext/extconf.rb']; s.add_dependency('greeter') }\n")
    hasher = Fledge::PathGem.new(name: "hasher", version: "1.0", folder: File.join(@root, "gems/hasher"), app_path: "gems/hasher", glob: "*.gemspec", inside: true)
    helper = greeter("gems/greeter", [])
    android = Fledge::MobilePlatform.find("android")
    gems = gems(hasher, bundle: Class.new(Locked) { define_method(:project_gem) { |name| helper if name == "greeter" } })

    gems.for(android, runtime: Fledge::RuntimeContents.read(FakeRuntime.write(@dir, android)))

    assert_equal ["greeter"], gems.extension_dependencies.keys.map(&:name)
  end

  # What the project's rules keep out of the app stays out: a folder a
  # CACHEDIR.TAG marks and the folder the build goes to may hold compiled
  # files of earlier builds, and cleaning changes only the bytes of
  # files the app ships anyway.
  def test_cleaning_adds_no_compiled_file_the_project_leaves_out
    gem = greeter(".", %w[libc.so.6])
    old = Binaries.elf(needed: %w[libc.so.6], runpath: "/opt/xml/lib")
    write("dist/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55\n")
    write("dist/old/left.so", old)
    write("build/old/out.so", old)
    gems = gems(gem)

    gems.for(LINUX, runtime: contents)
    entries = Fledge::Assembly.app_entries(@project.entries(skip: [File.join(@root, "build")]), gems.app_files, gems.replacements)

    refute(entries.any? { |entry| entry.path.start_with?("app/dist/", "app/build/") && entry.type == :file && entry.path.end_with?(".so") })
    assert_includes entries.map(&:path), "app/lib/greeter.so"
  end

  # A gem in the project that has no extension or executable gives Fledge
  # nothing to build or write, but a compiled file in it, say one the
  # developer compiled in lib, ships in the app with the run paths of
  # their computer unless the gem goes through the steps every other
  # gem's compiled files go through.
  def test_a_gem_in_the_project_that_holds_only_a_compiled_file_ships_it_with_only_the_run_paths_relative_to_it
    ["gems/greeter", "."].each do |folder|
      FileUtils.rm_rf(File.join(@root, "gems"))
      gem = greeter(folder, %w[libc.so.6])
      top = (folder == ".") ? "" : "#{folder}/"
      write("#{top}lib/greeter.so", Binaries.elf(needed: %w[libc.so.6], runpath: "/opt/xml/lib:${ORIGIN}/../lib"))
      gems = gems(gem, bundle: Plain)

      assert_empty gems.for(LINUX, runtime: contents)

      assert_equal ["${ORIGIN}/../lib"], run_paths(gems.replacements.fetch("#{top}lib/greeter.so")), folder
    end
  end

  def test_the_libraries_a_compiled_file_of_a_gem_in_the_project_needs_are_judged_though_the_gem_has_no_extension
    gem = greeter("gems/greeter", %w[libc.so.6 libxml2.so.2])

    error = assert_raises(Fledge::Error) { gems(gem, bundle: Plain).for(LINUX, runtime: contents) }

    assert_includes error.message, "lib/greeter.so needs libxml2.so.2"
  end

  def test_a_gem_in_the_project_with_no_compiled_file_the_app_ships_goes_through_no_step
    gem = greeter("gems/greeter", %w[libc.so.6])
    write("gems/greeter/greeter.gemspec", "Gem::Specification.new { |s| s.name = 'greeter'; s.version = '1.0'; s.summary = 'x'; s.authors = ['x']; s.required_ruby_version = '< 1' }\n")
    write("gems/greeter/tmp/ignored.so", Binaries.elf(needed: %w[libc.so.6 libxml2.so.2]))
    FileUtils.rm(File.join(@root, "gems/greeter/lib/greeter.so"))
    write("gems/greeter/lib/greeter.rb", "")
    gems = gems(gem, "gems/greeter/tmp", bundle: Plain)

    assert_empty gems.for(LINUX, runtime: contents)
    assert_empty gems.replacements
  end

  # The folder this build goes to and a folder a CACHEDIR.TAG marks hold
  # the files of earlier builds, which the app doesn't have, so neither
  # their libraries nor their run paths are anything to the build.
  def test_a_compiled_file_the_project_never_ships_is_not_read_cleaned_or_judged
    gem = greeter(".", %w[libc.so.6])
    cleaned = Binaries.elf(needed: %w[libc.so.6], runpath: "/opt/xml/lib")
    judged = Binaries.elf(needed: %w[libc.so.6 libxml2.so.2])
    write("dist/MyApp/app/lib/greeter.so", cleaned)
    write("dist/MyApp/app/lib/judged.so", judged)
    write("built/out.so", judged)
    write("tmp/tagged/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55\n")
    write("tmp/tagged/left.so", judged)
    gems = gems(gem, skip: [File.join(@root, "dist"), File.join(@root, "built")])

    assert_empty gems.for(LINUX, runtime: contents)

    assert_equal ["lib/greeter.so"], gems.replacements.keys
  end

  # A phone's project is compiled for the phone, so this computer's
  # format in a gem of the project is no concern of the app's.
  def test_a_gem_in_the_project_that_holds_only_a_compiled_file_goes_through_no_step_for_a_phone
    gem = greeter("gems/greeter", %w[libc.so.6])
    write("gems/greeter/lib/greeter.so", Binaries.elf(needed: %w[libc.so.6 libxml2.so.2]))
    android = Fledge::MobilePlatform.find("android")

    gems = gems(gem, bundle: Plain)

    gems.for(android, runtime: Fledge::RuntimeContents.read(FakeRuntime.write(@dir, android)))

    assert_empty gems.replacements
  end
end
