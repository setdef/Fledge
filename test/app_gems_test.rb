# frozen_string_literal: true

require_relative "test_helper"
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
    def bundler_for(*, **) = nil
  end
  Nothing = Object.new
  def Nothing.binstubs(_packages) = {}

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

  def gems(gem, *ignored)
    app = Fledge::App.new(root: @root, name: "App", gemfile: nil, config: Fledge::Config.none, programs: [])
    project = Fledge::ProjectFiles.new(app, ignored: Ignored.new(ignored))
    Fledge::AppGems.new(app:, bundle: Locked.new(gem), fetcher: nil, checkouts: nil, compiler: Nothing, project:)
  end

  def contents = Fledge::RuntimeContents.read(FakeRuntime.write(@dir, LINUX))

  def test_the_app_needs_the_ignored_libraries_a_gem_in_the_project_loads
    TestReaders.need(self, :elf)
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

  # A compiled file the developer's Ruby made, say, which the app never
  # gets, is no reason to refuse the gem, and provides it no library.
  def test_an_ignored_compiled_file_of_a_gem_in_the_project_is_not_judged
    TestReaders.need(self, :elf)
    gem = greeter("gems/greeter", ["libm.so.6"])
    write("gems/greeter/lib/stale.so", Binaries.elf(needed: %w[libc.so.6 libxml2.so.2]))

    assert_empty gems(gem, "gems/greeter/lib/stale.so").for(LINUX, runtime: contents)
    error = assert_raises(Fledge::Error) { gems(gem).for(LINUX, runtime: contents) }
    assert_includes error.message, "lib/stale.so needs libxml2.so.2"
  end
end
