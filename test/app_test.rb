# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/gems"

class AppTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    # A folder that marks where a search for a project's root stops, as a
    # repository's top does, so nothing above the test's folder counts.
    FileUtils.mkdir_p(File.join(@dir, ".git"))
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def at(path, home: File.join(@dir, "home")) = Fledge::App.at(path, home:)

  def write(path, content = "")
    full = File.join(@dir, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, content)
    full
  end

  def test_a_lone_script_is_a_project_of_its_own_folder_named_for_it_camelized
    script = write("my_game/main.rb", "puts 1\n")

    app = at(script)

    assert_equal File.join(@dir, "my_game"), app.root
    assert_equal ["main.rb", "MyGame", nil], [app.entry, app.name, app.gemfile]
  end

  def test_a_folder_means_its_main_rb
    write("hello/main.rb")
    app = at(File.join(@dir, "hello"))

    assert_equal ["main.rb", "Hello"], [app.entry, app.name]
  end

  def test_a_relative_path_becomes_absolute
    write("hello/main.rb")

    Dir.chdir(@dir) { assert_equal File.join(Dir.pwd, "hello"), at("hello/main.rb").root }
  end

  def test_the_executable_of_a_gem_shaped_project_is_relative_to_its_root
    root = FakeProject.write(@dir, name: "my_cool_app")

    app = at(File.join(root, "exe", "my_cool_app"))

    assert_equal [root, "exe/my_cool_app", "MyCoolApp", "Gemfile"], [app.root, app.entry, app.name, app.gemfile]
  end

  def test_a_gem_shaped_projects_folder_means_its_only_executable
    root = FakeProject.write(@dir, name: "my_cool_app")

    assert_equal "exe/my_cool_app", at(root).entry
  end

  def test_a_script_in_an_app_with_a_gemfile_belongs_to_the_app_named_for_its_folder
    write("server_app/Gemfile", "source \"https://rubygems.org\"\n")
    server = write("server_app/bin/server", "puts 1\n")

    app = at(server)

    assert_equal [File.join(@dir, "server_app"), "bin/server", "ServerApp", "Gemfile"], [app.root, app.entry, app.name, app.gemfile]
  end

  def test_gems_rb_is_a_gemfile_too
    write("tool/gems.rb")
    script = write("tool/bin/tool")

    assert_equal "gems.rb", at(script).gemfile
  end

  def test_a_fledge_kdl_marks_a_root_and_may_name_the_app
    write("outer/Gemfile")
    write("outer/inner/fledge.kdl", "name \"Inner Game\"\n")
    script = write("outer/inner/main.rb")

    app = at(script)

    assert_equal [File.join(@dir, "outer/inner"), "Inner Game", nil], [app.root, app.name, app.gemfile]
  end

  # A lone script's fledge.yml, the YAML file Fledge read before, still
  # marks its root, so that it is refused, not passed over for the
  # Gemfile above it.
  def test_a_fledge_yml_marks_a_root_and_is_refused
    write("outer/Gemfile")
    write("outer/inner/fledge.yml", "name: Inner Game\n")
    script = write("outer/inner/main.rb")

    error = assert_raises(Fledge::Error) { at(script) }
    assert error.message.start_with?("#{File.join(@dir, 'outer/inner/fledge.yml')}: Fledge reads fledge.kdl"), error.message
  end

  def test_the_search_for_a_root_stops_at_a_repositorys_top
    write("Gemfile")
    FileUtils.mkdir_p(File.join(@dir, "repo/.git"))
    script = write("repo/scripts/tool.rb")

    assert_equal File.join(@dir, "repo/scripts"), at(script).root
  end

  def test_a_project_at_the_home_folder_is_refused
    home = File.join(@dir, "home")
    write("home/Gemfile")
    script = write("home/scripts/tool.rb")

    error = assert_raises(Fledge::Error) { at(script, home:) }
    assert_equal "#{script} would belong to a project at your home folder, #{home}, which Fledge won't ship. " \
      "Move the app into a folder of its own.", error.message
  end

  def test_a_missing_path_is_an_error
    error = assert_raises(Fledge::Error) { at(File.join(@dir, "nope")) }

    assert_equal "#{File.join(@dir, 'nope')} does not exist. Build the program you run, such as exe/my_app or main.rb.", error.message
  end

  def test_a_folder_without_one_program_says_what_to_build
    write("empty/README")
    error = assert_raises(Fledge::Error) { at(File.join(@dir, "empty")) }
    assert_equal "#{File.join(@dir, 'empty')} is a folder with no main.rb, and its project names no one program to ship. " \
      "Build the program you run, such as fledge build #{File.join(@dir, 'empty', 'exe', 'my_app')}.", error.message

    root = FakeProject.write(@dir, name: "two")
    gemspec = File.join(root, "two.gemspec")
    File.write(gemspec, File.read(gemspec).sub('spec.executables = ["two"]', "spec.executables = %w[one two]"))
    error = assert_raises(Fledge::Error) { at(root) }
    assert_equal "#{root} is a folder with no main.rb, and its project names no one program to ship. " \
      "Build the program you run, exe/one or exe/two.", error.message
  end

  # Bundler evaluates a gemspec after the Gemfile, which finds the
  # project as Bundler.root, and from the gemspec's own folder, so one
  # that names a constant the Gemfile's code defined, or
  # loads a file by a path from that folder, works under bundle exec; its
  # program and version are the app's.
  def test_a_gemspec_is_read_as_bundler_reads_it
    root = FakeProject.write(@dir, name: "after_gemfile")
    write("after_gemfile/lib/after_gemfile/version.rb", "module AfterGemfileApp\n  VERSION = \"2.3.4\"\nend\n")
    File.write(File.join(root, "Gemfile"),
      "source \"https://rubygems.org/\"\n\nrequire Bundler.root.join(\"lib/after_gemfile/version\").to_s\ngemspec\n")
    gemspec = File.join(root, "after_gemfile.gemspec")
    File.write(gemspec, File.read(gemspec).sub('spec.version = "0.1.0"', "spec.version = AfterGemfileApp::VERSION"))

    app = at(root)

    assert_equal "exe/after_gemfile", app.entry
    assert_equal "2.3.4", app.identity.version

    root = FakeProject.write(@dir, name: "relative_load")
    write("relative_load/lib/relative_load/version.rb", "module RelativeLoadApp\n  VERSION = \"3.4.5\"\nend\n")
    gemspec = File.join(root, "relative_load.gemspec")
    File.write(gemspec, "load \"lib/relative_load/version.rb\"\n" \
      "#{File.read(gemspec).sub('spec.version = "0.1.0"', 'spec.version = RelativeLoadApp::VERSION')}")

    assert_equal "3.4.5", at(root).identity.version
  end

  # Fledge reads an app in its caller's process, such as a Rake task
  # under bundle exec, where later Bundler calls find their Gemfile by
  # BUNDLE_GEMFILE or, when it's unset, in the folders above the working
  # folder.
  def test_reading_a_gemspec_leaves_bundle_gemfile_as_it_was
    root = FakeProject.write(@dir, name: "my_cool_app")
    saved = ENV.fetch("BUNDLE_GEMFILE", nil)

    found = [File.join(@dir, "elsewhere", "Gemfile"), nil].map do |gemfile|
      ENV["BUNDLE_GEMFILE"] = gemfile
      at(root)
      ENV.fetch("BUNDLE_GEMFILE", nil)
    end

    assert_equal [File.join(@dir, "elsewhere", "Gemfile"), nil], found
  ensure
    ENV["BUNDLE_GEMFILE"] = saved
  end

  def test_a_gemspec_without_a_gemfile_says_how_to_add_one
    root = FakeProject.write(@dir, name: "lonely")
    File.delete(File.join(root, "Gemfile"))

    error = assert_raises(Fledge::Error) { at(File.join(root, "exe/lonely")) }
    assert_equal "#{root} has a gemspec but no Gemfile. Fledge ships the gems Bundler locks: add a Gemfile holding " \
      "source \"https://rubygems.org\" and gemspec, run fledge bundle lock, and build again.", error.message
  end

  def test_camelize_makes_a_name_as_bundler_names_a_gems_module
    {
      "my_cool_app" => "MyCoolApp",
      "rack-test" => "RackTest",
      "hello" => "Hello",
      "Ünïcödé app" => "ÜnïcödéApp",
      "x__y" => "XY",
      "camelCase" => "CamelCase",
    }.each { |name, expected| assert_equal expected, Fledge::App.camelize(name), name }
  end

  def test_names_no_system_can_hold_are_refused
    write("___/main.rb")
    error = assert_raises(Fledge::Error) { at(File.join(@dir, "___/main.rb")) }
    assert_equal "The app's name, \"\", made from \"___\", is empty. Give the app a name in fledge.kdl, such as name \"Cool App\".",
      error.message

    write("con/main.rb")
    error = assert_raises(Fledge::Error) { at(File.join(@dir, "con/main.rb")) }
    assert_match(/\AThe app's name, "Con", made from "con", is a name Windows keeps for itself\./, error.message)

    write("named/fledge.kdl", "name \"a:b\"\n")
    error = assert_raises(Fledge::Error) { at(write("named/main.rb")) }
    assert_equal "#{File.join(@dir, 'named', 'fledge.kdl')} names the app \"a:b\", but that holds a character some systems' " \
      "file names cannot. Give the app a name in fledge.kdl, such as name \"Cool App\".", error.message
  end

  # A project of several programs: a console one and a
  # windowed one, each with its own entry and identity, and the project's
  # version and publisher.
  def write_programs
    write("game/fledge.kdl", <<~KDL)
      name MyGame
      version "1.2.0"
      publisher Example
      program "bin/cli"
      program "gui/main.rb" name=MyGame kind=windowed identifier="com.example.MyGame"
    KDL
    write("game/bin/cli")
    write("game/gui/main.rb")
    write("game/bin/protocol")
    File.join(@dir, "game")
  end

  def test_a_folder_of_a_project_with_programs_means_all_of_them
    app = at(write_programs)

    assert_equal "MyGame", app.name
    assert_equal [%w[cli bin/cli console], %w[MyGame gui/main.rb windowed]],
      app.programs.map { |program| [program.name, program.entry, program.identity.kind] }
    assert_equal [nil, "com.example.MyGame"], app.programs.map { |program| program.identity.identifier }
    assert_equal [%w[1.2.0 Example]] * 2, app.programs.map { |program| [program.identity.version, program.identity.publisher] }
    assert_equal ["MyGame", "gui/main.rb", "MyGame"], [app.main.name, app.entry, app.identity.name]
    assert_equal "MyGame", at(File.join(@dir, "game", "bin")).name, "any folder of the project means the project"
  end

  # A windowed program is what a person sees in the Dock, the Start
  # menu, and the window list, so with no name of its own it takes the
  # project's, as an app of one program does, not its file's: a
  # gui/main.rb is not "main". A console program keeps its file's name,
  # the command someone types.
  def test_a_windowed_program_with_no_name_takes_the_projects
    write("my_game/fledge.kdl", "program \"gui/main.rb\" kind=windowed identifier=\"com.example.MyGame\"\nprogram \"bin/cli\"\n")
    write("my_game/gui/main.rb")
    write("my_game/bin/cli")
    root = File.join(@dir, "my_game")

    assert_equal [%w[MyGame gui/main.rb], %w[cli bin/cli]], at(root).programs.map { |program| [program.name, program.entry] }
    assert_equal %w[MyGame MyGame], [at(root).identity.name, at(File.join(root, "gui/main.rb")).name]
    write("my_game/fledge.kdl", "name \"My Game\"\nprogram \"gui/main.rb\" kind=windowed identifier=\"com.example.MyGame\"\n")
    assert_equal ["My Game", "My Game"], [at(root).main.name, at(File.join(root, "gui/main.rb")).name]
  end

  # The project's name, taken by the windowed program, still may not be
  # another program's, ignoring case.
  def test_a_windowed_program_named_for_the_project_may_not_share_a_name
    write("cli/fledge.kdl", "program \"gui.rb\" kind=windowed identifier=\"com.example.Cli\"\nprogram \"bin/cli\"\n")
    write("cli/gui.rb")
    write("cli/bin/cli")

    error = assert_raises(Fledge::Error) { at(File.join(@dir, "cli")) }
    assert_equal "#{File.join(@dir, 'cli', 'fledge.kdl')}: gui.rb and bin/cli are both named Cli; give each its own", error.message
  end

  # Without a windowed program, the first is the one a phone runs.
  def test_the_main_program_is_the_windowed_one_or_else_the_first
    write("tools/fledge.kdl", "program \"b.rb\"\nprogram \"a.rb\"\n")
    write("tools/a.rb")
    write("tools/b.rb")

    app = at(File.join(@dir, "tools"))

    assert_equal %w[b a], app.programs.map(&:name)
    assert_equal ["b", "Tools"], [app.main.name, app.name]
  end

  # A path that names one of the programs builds it alone, as an app of
  # one program named after it.
  def test_a_file_one_of_the_programs_names_is_that_program_alone
    root = write_programs

    app = at(File.join(root, "gui/main.rb"))

    assert_equal ["MyGame", ["MyGame"], "com.example.MyGame"], [app.name, app.programs.map(&:name), app.identity.identifier]
    assert_equal "windowed", app.config.kind
    assert_nil app.config.programs
    cli = at(File.join(root, "bin/cli"))
    assert_equal ["cli", "bin/cli", "console", "1.2.0"], [cli.name, cli.entry, cli.identity.kind, cli.identity.version]
  end

  def test_a_file_the_programs_do_not_name_is_refused
    root = write_programs

    error = assert_raises(Fledge::Error) { at(File.join(root, "bin/protocol")) }
    assert_equal "#{File.join(root, 'bin/protocol')} is not one of the programs #{File.join(root, 'fledge.kdl')} lists. " \
      "Build the project, or one of bin/cli, gui/main.rb.", error.message
  end

  def test_a_program_with_no_file_is_refused
    root = write_programs
    File.delete(File.join(root, "bin/cli"))

    error = assert_raises(Fledge::Error) { at(root) }
    assert_equal "#{File.join(root, 'fledge.kdl')} lists the program bin/cli, but the project has no such file. " \
      "Name the program you run, such as program \"bin/cli\".", error.message
  end

  def test_a_program_with_a_name_no_system_can_hold_is_refused
    write("odd/fledge.kdl", "program \"main.rb\" name=con\n")
    write("odd/main.rb")

    error = assert_raises(Fledge::Error) { at(File.join(@dir, "odd")) }
    assert_match(/names the program main\.rb "con", but that is a name Windows keeps for itself/, error.message)
  end

  def test_a_windowed_program_needs_an_identifier
    write("win/fledge.kdl", "program \"main.rb\" kind=windowed\n")
    write("win/main.rb")

    error = assert_raises(Fledge::Error) { at(File.join(@dir, "win")) }
    assert_match(/a windowed app needs an identifier/, error.message)
  end

  def command_of(dir, kdl: nil, files: {}, path: ".")
    root = FakeApp.write(dir, "alibi")
    files.each do |name, content|
      FileUtils.mkdir_p(File.dirname(File.join(root, name)))
      File.write(File.join(root, name), content)
    end
    File.write(File.join(root, "fledge.kdl"), kdl) if kdl
    Fledge::App.at(File.join(root, path)).programs.map(&:command)
  end

  def gem_project(executable)
    {
"Gemfile" => "source \"https://rubygems.org\"\ngemspec\n",
"exe/#{executable}" => "",
"ripgrep.gemspec" => "Gem::Specification.new do |spec|\n  spec.name = \"ripgrep\"\n  spec.version = \"1.0.0\"\n" \
  "  spec.summary = \"Searches\"\n  spec.authors = [\"x\"]\n  spec.bindir = \"exe\"\n  spec.executables = [\"#{executable}\"]\nend\n",
}
  end

  def test_the_command_is_fledge_kdls_name
    Dir.mktmpdir do |dir|
      assert_equal ["greet"], command_of(dir, kdl: "name \"greet\"\n", files: gem_project("rg"))
    end
  end

  def test_the_command_is_else_the_gemspecs_executable_when_that_is_the_program
    Dir.mktmpdir do |dir|
      assert_equal ["rg"], command_of(dir, files: gem_project("rg"))
    end
  end

  def test_a_main_rb_with_neither_gives_no_command
    Dir.mktmpdir do |dir|
      assert_equal [nil], command_of(dir)
    end
  end

  def test_a_gemspecs_executable_that_is_not_the_program_gives_no_command
    Dir.mktmpdir do |dir|
      assert_equal [nil], command_of(dir, files: gem_project("rg"), path: "main.rb")
    end
  end

  def test_each_program_nodes_name_is_its_command
    Dir.mktmpdir do |dir|
      assert_equal %w[one two], command_of(dir, kdl: "program \"main.rb\" name=\"one\"\nprogram \"two\"\n", files: { "two" => "" })
    end
  end
end
