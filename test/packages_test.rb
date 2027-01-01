# frozen_string_literal: true

require "open3"
require "rubygems/package"
require "zlib"
require_relative "test_helper"
require_relative "support/assembly"

# The packages fledge.kdl's packages node asks a build for, written from
# fake runtimes. test/integration/packages_test.rb installs one with its
# package manager and runs the app through it.
class PackagesTest < Minitest::Test
  include AssemblyHelpers

  MUSL = Fledge::Platform.find("x86_64-linux-musl")

  def project(dir, kdl, name: "alibi")
    root = FakeApp.write(dir, name)
    File.write(File.join(root, "fledge.kdl"), kdl)
    root
  end

  KDL = <<~KDL
    version "2.0.0-beta.1"
    description "Checks alibis"
    publisher "Example, Inc."
    homepage "https://example.com"
    license "MIT OR Apache-2.0"
    links {
        source "https://github.com/example/alibi"
        changelog "https://example.com/changes"
        issues "https://example.com/issues"
    }
    packages {
        rubygems "alibi"
    }
  KDL

  def built(dir, root, platform: LINUX)
    out = File.join(dir, "dist")
    assembly = Fledge::Assembly.new(app: Fledge::App.at(root), platform:, runtime: FakeRuntime.write(dir, platform), out:)
    assembly.call
    assembly.beside_archive
  end

  def contents(gem_path)
    Gem::Package.new(gem_path).contents
  end

  def refusal(dir, root, platform: LINUX)
    assert_raises(Fledge::Error) { Fledge::Packages.for(Fledge::App.at(root), platform).check }.message
  end

  def test_a_project_that_asks_for_none_gets_none
    unix!
    Dir.mktmpdir do |dir|
      assert_empty built(dir, project(dir, "description \"x\"\n"))
    end
  end

  def test_a_project_that_asks_for_rubygems_gets_a_gem_of_the_platform_and_one_for_computers_with_no_build_beside_the_archive
    unix!
    Dir.mktmpdir do |dir|
      paths = built(dir, project(dir, KDL))

      gem = File.join(dir, "dist", "alibi-2.0.0.pre.beta.1-x86_64-linux-gnu.gem")
      assert_equal [gem, File.join(dir, "dist", "alibi-2.0.0.pre.beta.1.gem")], paths
      spec = Gem::Package.new(gem).spec
      assert_equal ["alibi", "2.0.0.pre.beta.1", "x86_64-linux-gnu"], [spec.name, spec.version.to_s, spec.platform.to_s]
      assert_equal ["Checks alibis", ["Example, Inc."], "https://example.com", %w[MIT Apache-2.0]],
        [spec.summary, spec.authors, spec.homepage, spec.licenses]
      assert_equal({
"source_code_uri" => "https://github.com/example/alibi",
"changelog_uri" => "https://example.com/changes",
"bug_tracker_uri" => "https://example.com/issues",
}, spec.metadata)
      assert_equal [["alibi"], ["lib"], []], [spec.executables, spec.require_paths, spec.dependencies]
      held = contents(gem)
      assert_includes held, "exe/alibi"
      assert_includes held, "lib/fledge_app/alibi.rb"
      assert_includes held, "libexec/Alibi"
      assert_includes held, "libexec/fledge.cfg"
      assert_includes held, "libexec/app/main.rb"
      assert_equal ["Alibi-x86_64-linux", "Alibi-x86_64-linux.tar.gz", *paths.map { |path| File.basename(path) }], left_in(dir).sort, "no work folder is left"
    end
  end

  def test_a_gem_for_musl_is_for_musl_alone
    unix!
    Dir.mktmpdir do |dir|
      assert_equal %w[alibi-2.0.0.pre.beta.1-x86_64-linux-musl.gem alibi-2.0.0.pre.beta.1.gem], built(dir, project(dir, KDL), platform: MUSL).map { |path| File.basename(path) }
    end
  end

  def test_a_gem_for_a_mac_is_named_as_rubygems_names_the_platform
    unix!
    Dir.mktmpdir do |dir|
      assert_equal %w[alibi-2.0.0.pre.beta.1-arm64-darwin.gem alibi-2.0.0.pre.beta.1.gem], built(dir, project(dir, KDL), platform: MACOS).map { |path| File.basename(path) }
    end
  end

  def test_the_starter_runs_the_apps_program_with_the_words_it_was_given
    unix!
    Dir.mktmpdir do |dir|
      gem = built(dir, project(dir, KDL)).first
      package = Gem::Package.new(gem)
      package.extract_files(File.join(dir, "installed"))
      starter = File.join(dir, "installed", "libexec", "Alibi")
      File.write(starter, "#!/bin/sh\nfor word in \"$@\"; do echo \"$word\"; done\nexit 3\n")

      out, status = Open3.capture2(RbConfig.ruby, File.join(dir, "installed", "exe", "alibi"), "it's", "a b", "*", "")

      assert_equal ["it's\na b\n*\n\n", 3], [out, status.exitstatus]
    end
  end

  def test_each_program_of_several_gets_a_command_of_its_name
    unix!
    Dir.mktmpdir do |dir|
      root = project(dir, %(#{KDL}program "main.rb" name="alibi"\nprogram "bin/check"\n))
      FileUtils.mkdir_p(File.join(root, "bin"))
      File.write(File.join(root, "bin/check"), "")

      spec = Gem::Package.new(built(dir, root).first).spec

      assert_equal %w[alibi check], spec.executables
    end
  end

  def test_an_app_of_one_program_takes_the_name_fledge_kdl_gives_as_its_command
    unix!
    Dir.mktmpdir do |dir|
      spec = Gem::Package.new(built(dir, project(dir, "name \"greet\"\n#{KDL.sub('rubygems "alibi"', 'rubygems "greet-cli"')}")).first).spec

      assert_equal ["greet-cli", ["greet"]], [spec.name, spec.executables]
    end
  end

  def test_each_platforms_gem_is_named_for_it
    Dir.mktmpdir do |dir|
      app = Fledge::App.at(project(dir, KDL))
      names = [LINUX, MUSL, MACOS, WINDOWS, Fledge::Platform.find("aarch64-linux-musl"), Fledge::Platform.find("aarch64-mingw-ucrt")]
        .map { |platform| Fledge::Packages.for(app, platform).file_patterns.first }

      assert_equal %w[x86_64-linux-gnu x86_64-linux-musl arm64-darwin x64-mingw-ucrt aarch64-linux-musl aarch64-mingw-ucrt].map { |platform| "alibi-2.0.0.pre.beta.1-#{platform}.gem" }, names
    end
  end

  # RubyGems.org takes a gem's platform from original_platform, and gem
  # install, run in the folder of a gem whose two differ, finds no spec.
  def test_each_platforms_gem_says_its_platform_as_rubygems_reads_it
    Dir.mktmpdir do |dir|
      app = Fledge::App.at(project(dir, KDL))
      folder = File.join(dir, "Alibi")
      FileUtils.mkdir_p(folder)
      names = %w[x86_64-linux-gnu aarch64-linux-gnu x86_64-linux-musl aarch64-linux-musl arm64-darwin x64-mingw-ucrt aarch64-mingw-ucrt]

      said = names.map do |name|
        packages = Fledge::Packages.for(app, Fledge::Platform.find(name.delete_suffix("-gnu")))
        spec = Gem::Package.new(packages.write(folder, work: File.join(dir, name), glibc: nil).first).spec
        [spec.platform.to_s, spec.original_platform.to_s]
      end

      assert_equal names.map { |name| [name, name] }, said
    end
  end

  # RubyGems 3.2.33 to 3.3.15 come with Linux distributions on glibc, and take
  # a musl gem there unless it refuses them (issue 682). Each then takes the
  # glibc gem, which has to accept them. 3.3.21 is the first that tells the
  # two apart, and takes the musl gem on musl.
  def test_a_musl_gem_alone_refuses_a_rubygems_that_takes_it_on_glibc
    Dir.mktmpdir do |dir|
      app = Fledge::App.at(project(dir, KDL))
      folder = File.join(dir, "Alibi")
      FileUtils.mkdir_p(folder)

      taken = [LINUX, MUSL, MACOS, WINDOWS].to_h do |platform|
        gem = Fledge::Packages.for(app, platform).write(folder, work: File.join(dir, platform.to_s), glibc: nil).first
        required = Gem::Package.new(gem).spec.required_rubygems_version
        [platform.to_s, %w[3.2.33 3.3.5 3.3.11 3.3.15 3.3.20 3.3.21].select { |version| required.satisfied_by?(Gem::Version.new(version)) }]
      end

      every = %w[3.2.33 3.3.5 3.3.11 3.3.15 3.3.20 3.3.21]
      assert_equal({ "x86_64-linux" => every, "x86_64-linux-musl" => %w[3.3.21], "arm64-darwin" => every, "x64-mingw-ucrt" => every }, taken)
    end
  end

  def test_a_gem_says_what_fledge_kdl_says_and_nothing_it_does_not
    unix!
    Dir.mktmpdir do |dir|
      spec = Gem::Package.new(built(dir, project(dir, "description \"Checks alibis\"\npublisher \"x\"\npackages { rubygems \"alibi\" }\n")).first).spec

      assert_equal ["Checks alibis", [], {}], [spec.description, spec.licenses, spec.metadata]
    end
  end

  def test_the_long_description_is_the_gems_description_and_one_license_of_several_parts_is_one
    unix!
    Dir.mktmpdir do |dir|
      kdl = "description \"Checks alibis\"\nlong-description \"Checks them all.\"\npublisher \"x\"\n" \
        "license \"(MIT AND Zlib) OR Apache-2.0\"\npackages { rubygems \"alibi\" }\n"
      spec = Gem::Package.new(built(dir, project(dir, kdl)).first).spec

      assert_equal ["Checks alibis", "Checks them all.", ["(MIT AND Zlib) OR Apache-2.0"]], [spec.summary, spec.description, spec.licenses]
    end
  end

  def test_a_gem_has_a_file_that_says_it_is_no_library
    unix!
    Dir.mktmpdir do |dir|
      Gem::Package.new(built(dir, project(dir, KDL)).first).extract_files(File.join(dir, "installed"))

      assert_equal "# Written by fledge build: alibi is the command this gem installs, and has no library.\n",
        File.read(File.join(dir, "installed", "lib", "fledge_app", "alibi.rb"))
    end
  end

  # fledge build warns of the one and not of the other, whose installation
  # stops (test/whole_app_gems_test.rb).
  def test_fledge_knows_the_gem_that_holds_the_app_from_the_one_that_holds_none
    unix!
    Dir.mktmpdir do |dir|
      assert_equal [true, false], built(dir, project(dir, KDL)).map { |path| Fledge::Packages::Placeholder.in?(Fledge::GemPackage.new(path)) }
    end
  end

  # What a developer's umask hides from others must not be hidden in the
  # gem they publish, and the work folder's other files are no part of it.
  def test_a_gem_holds_the_built_app_with_its_modes_and_nothing_else_of_the_work_folder
    unix!
    Dir.mktmpdir do |dir|
      root = project(dir, KDL)
      built(dir, root)
      work = File.join(dir, "work")
      FileUtils.mkdir_p(work)
      File.write(File.join(work, "another-package"), "x")
      umask = File.umask(0o077)
      begin
        gem = Fledge::Packages.for(Fledge::App.at(root), LINUX).write(File.join(dir, "dist", "Alibi-x86_64-linux"), work:, glibc: nil).first
      ensure
        File.umask(umask)
      end

      modes = modes(gem)
      assert_equal 0o755, modes.fetch("libexec/Alibi") & 0o777
      assert_equal 0o644, modes.fetch("libexec/app/main.rb") & 0o777
      refute_includes modes.keys, "another-package"
      refute_includes modes.keys, "libexec"
    end
  end

  # The mode of each entry of the gem at +path+, by its name.
  def modes(path)
    found = {}
    File.open(path, "rb") do |file|
      Gem::Package::TarReader.new(file) do |outer|
        outer.seek("data.tar.gz") do |data|
          Gem::Package::TarReader.new(Zlib::GzipReader.new(data)) { |inner| inner.each { |entry| found[entry.full_name] = entry.header.mode } }
        end
      end
    end
    found
  end

  def test_a_command_that_is_not_one_word_is_shown_the_word_to_give_it
    Dir.mktmpdir do |dir|
      alone = project(dir, "name \"Kitchen Timer\"\ndescription \"x\"\npublisher \"x\"\npackages { rubygems \"alibi\" }\n")

      assert refusal(dir, alone).end_with?("such as name \"kitchen-timer\"."), refusal(dir, alone)
    end
    Dir.mktmpdir do |dir|
      several = project(dir, "description \"x\"\npublisher \"x\"\npackages { rubygems \"alibi\" }\n" \
        "program \"main.rb\" name=\"Kitchen Timer\"\nprogram \"bin/check\"\n")
      FileUtils.mkdir_p(File.join(several, "bin"))
      File.write(File.join(several, "bin/check"), "")

      assert refusal(dir, several).end_with?("such as name \"kitchen-timer\", as name= on its program node."), refusal(dir, several)
    end
  end

  # Windows has no exec, so its starter waits for the app.
  def test_the_starter_is_the_platforms_own
    program = Fledge::App::Program.new(name: "alibi", entry: "main.rb", identity: nil, command: nil)
    windows, linux = [WINDOWS, LINUX].map { |platform| Fledge::Packages::RubyStarter.new(program, platform, "../libexec").source }

    assert_includes windows, "pid = spawn("
    assert_includes windows, "Process.wait2(pid)"
    assert_includes windows, "../libexec/alibi.exe"
    assert_includes linux, "  exec([program, program], *ARGV)\n"
    refute_includes linux, "spawn("
  end

  def test_a_windowed_program_is_refused
    Dir.mktmpdir do |dir|
      root = project(dir, "kind windowed\nidentifier \"com.example.Alibi\"\ndescription \"x\"\npublisher \"x\"\npackages { rubygems \"alibi\" }\n")

      assert_match(/fledge\.kdl: packages: Alibi is windowed.*installers/, refusal(dir, root))
    end
  end

  def test_a_package_with_no_description_is_refused_with_what_to_write
    Dir.mktmpdir do |dir|
      root = project(dir, "publisher \"x\"\npackages { rubygems \"alibi\" }\n")

      assert_match(/fledge\.kdl: packages: rubygems needs a description.*description "/, refusal(dir, root))
    end
  end

  def test_a_gem_with_no_author_is_refused_with_what_to_write
    Dir.mktmpdir do |dir|
      root = project(dir, "description \"x\"\npackages { rubygems \"alibi\" }\n")

      assert_match(/fledge\.kdl: packages: rubygems needs a publisher.*publisher "/, refusal(dir, root))
    end
  end

  def test_a_command_that_is_not_one_word_is_refused
    Dir.mktmpdir do |dir|
      root = project(dir, "name \"Kitchen Timer\"\ndescription \"x\"\npublisher \"x\"\npackages { rubygems \"alibi\" }\n")

      assert_match(/fledge\.kdl: packages: .*Kitchen Timer.*one word.*name/, refusal(dir, root))
    end
  end

  def test_what_rubygems_itself_refuses_is_refused_before_anything_is_compiled
    Dir.mktmpdir do |dir|
      root = project(dir, "description \"x\"\npublisher \"x\"\nlinks { source \"http://localhost/alibi\" }\npackages { rubygems \"alibi\" }\n")

      assert_match(/fledge\.kdl: packages: rubygems: RubyGems can't take this gem: .*source_code_uri/, refusal(dir, root))
    end
  end

  def test_a_build_removes_the_gem_an_earlier_build_left_when_it_fails
    unix!
    Dir.mktmpdir do |dir|
      root = project(dir, KDL)
      gem = built(dir, root).first
      runtime = FakeRuntime.write(dir, LINUX, extra: [Fledge::Entry.file("app/main.rb", "x")])

      assert_raises(Fledge::Error) { Fledge::Assembly.new(app: Fledge::App.at(root), platform: LINUX, runtime:, out: File.join(dir, "dist")).call }

      refute_path_exists gem
    end
  end

  def test_a_file_of_a_package_is_its_content_to_read_or_to_run
    plain = Fledge::Packages::PackedFile.of("a", "x")
    runnable = Fledge::Packages::PackedFile.of("b", "y", executable: true)

    assert_equal [["a", 0o644, nil, "x"], ["b", 0o755, nil, "y"]], [plain, runnable].map { |file| [file.path, file.mode, file.source, file.read] }
  end

  def test_an_assembly_has_written_nothing_beside_its_archive_before_it_is_called
    Dir.mktmpdir do |dir|
      assembly = Fledge::Assembly.new(app: Fledge::App.at(project(dir, KDL)), platform: LINUX, runtime: "unread", out: dir)

      assert_empty assembly.beside_archive
    end
  end
end
