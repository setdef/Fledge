# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/gems"

# What a phone app carries of the files a gem's builds left, one for each
# of the phone's targets (Fledge::MobileExtensions::LeftFiles). A gem's
# real package, and its folder as each target's build left it, written
# here; nothing is compiled.
class MobileExtensionsLeftFilesTest < Minitest::Test
  FILES = {
    "lib/tabled.rb" => "require 'tabled/tabled'\n",
    "ext/tabled/extconf.rb" => "create_makefile('tabled/tabled')\n",
  }.freeze

  TARGETS = %w[aarch64-linux-android x86_64-linux-android].freeze

  def setup
    @dir = Dir.mktmpdir
    @package = Fledge::GemPackage.new(FakeGem.build(@dir, "tabled", "1.0.0", files: FILES, extensions: ["ext/tabled/extconf.rb"]).path)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # Each target's folder, with the gem's own files and what the build
  # wrote for that target: +built+ gives each path's bytes for a target.
  def builds(built)
    TARGETS.map do |target|
      root = File.join(@dir, target, "tabled-1.0.0")
      FILES.merge(built.transform_values { |bytes| bytes.call(target) }).each do |path, content|
        FileUtils.mkdir_p(File.dirname(File.join(root, path)))
        File.binwrite(File.join(root, path), content)
      end
      Fledge::MobileExtensions::LeftFiles.of(@package, root)
    end
  end

  def carried(built)
    Fledge::MobileExtensions::LeftFiles.common(builds(built)).to_h { |entry| [entry.path, entry.content] }
  end

  # Data an extconf.rb writes alike for every target is carried at its
  # path, where the gem's Ruby reads it under bundle exec; a file the
  # build rewrote among the gem's own too.
  def test_what_every_targets_build_left_alike_is_carried
    assert_equal({ "data/table.txt" => "from the build\n", "lib/tabled.rb" => "require 'tabled/tabled'\nTABLE = 1\n" },
      carried("data/table.txt" => -> (_) { "from the build\n" }, "lib/tabled.rb" => -> (_) { "require 'tabled/tabled'\nTABLE = 1\n" }))
  end

  # A file one target's build wrote is not that file for another, so no
  # target's is carried with the files every target shares.
  def test_what_the_targets_builds_left_differently_is_not_carried
    assert_empty carried("data/arch.txt" => -> (target) { "#{target}\n" })
  end

  # A Makefile and mkmf.log name their target's compiler and the folders
  # of this computer, and no app loads either, so neither is carried, for
  # every target or for one.
  def test_no_file_a_build_writes_for_itself_is_carried
    built = builds("ext/tabled/Makefile" => -> (target) { "CC = #{target}26-clang\n" }, "ext/tabled/mkmf.log" => -> (_) { "/home/builder\n" })

    assert_empty Fledge::MobileExtensions::LeftFiles.common(built)
    assert_empty Fledge::MobileExtensions::LeftFiles.apart(TARGETS.zip(built).to_h).values.flatten
  end

  # What a target's build left that the others' did not leave alike is
  # that target's own, carried apart for it: data an extconf.rb writes
  # for its target, but not what every build left alike.
  def test_what_the_targets_builds_left_differently_is_each_targets_own
    built = builds("data/arch.txt" => -> (target) { "#{target}\n" }, "data/table.txt" => -> (_) { "from the build\n" })
    apart = Fledge::MobileExtensions::LeftFiles.apart(TARGETS.zip(built).to_h)

    assert_equal(TARGETS.to_h { |target| [target, { "data/arch.txt" => "#{target}\n" }] },
      apart.transform_values { |entries| entries.to_h { |entry| [entry.path, entry.content] } })
  end

  # A phone runs compiled code only from the app's executable, its
  # frameworks, or its native libraries: a library, an archive, or a program
  # is not carried among the gem's files, whatever its name, even when
  # every target left it alike, as a build script compiled for this
  # computer is.
  def test_compiled_code_is_not_carried
    compiled = {
      "ext/tabled/tabled.so" => -> (_) { "\x7FELF\x02\x01\x01".b },
      "target/release/deps/libtabled.rlib" => -> (_) { "!<arch>\ntabled.o/".b },
      "target/release/build-script-build" => -> (_) { [0xCF, 0xFA, 0xED, 0xFE, 7, 0, 0, 1].pack("C*") },
    }

    assert_empty carried(compiled)
  end

  # Fledge's own report of an extension's build is not the gem's build's.
  def test_the_files_fledges_build_writes_are_not_carried
    assert_empty carried("ext/tabled/fledge-report.json" => -> (_) { "[]" })
  end

  # An app's gems together: a library that two gems link is one library of
  # the app's, and what each gem's targets left alike ships once.
  def test_the_builds_of_several_gems_come_together_by_target
    shared = Fledge::MobileExtensions::ForeignLibrary.new(gem: "one", file: "libSDL3.a", path: "/work/sdl", links: [])
    gems = %w[one two].map do |name|
      library = Fledge::MobileExtensions::Library.new(gem: name, feature: name, path: "/work/#{name}.bundle", flags: [], links: [])
      TARGETS.to_h do |target|
        left = [Fledge::Entry.file("#{name}/table", "same"), Fledge::Entry.file("#{name}/target", target)]
        [target, Fledge::MobileExtensions::GemBuild.new(libraries: [library], ffi_libraries: [], foreign_libraries: [shared], left:)]
      end
    end
    targets = TARGETS.map { |name| Fledge::MobileExtensions::Target.new(name:, root: "", arch_dir: "", libdir: "", environment: {}, abi: nil) }

    built = Fledge::MobileExtensions::Built.of(gems, targets:)

    assert_equal TARGETS, built.targets.keys
    built.targets.each_value do |build|
      assert_equal %w[one two], build.libraries.map(&:feature)
      assert_equal [shared], build.foreign_libraries
    end
    assert_equal %w[one/table two/table], built.left.map(&:path)
    assert_equal TARGETS.to_h { |target| [target, [["one/target", target], ["two/target", target]]] },
      built.apart.transform_values { |entries| entries.map { |entry| [entry.path, entry.content] } }
  end
end
