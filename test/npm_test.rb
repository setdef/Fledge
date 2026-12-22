# frozen_string_literal: true

require "json"
require "open3"
require "rubygems/package"
require "stringio"
require "zlib"
require_relative "test_helper"
require_relative "support/assembly"

# The packages fledge.kdl's packages node asks a build for with npm, written
# from fake runtimes and folders. test/integration/built_app_test.rb
# installs them with npm and runs the app through them.
class NpmTest < Minitest::Test
  include AssemblyHelpers

  MUSL = Fledge::Platform.find("x86_64-linux-musl")

  KDL = <<~KDL
    version "2.0.0-beta.1"
    description "Checks alibis"
    publisher "Example, Inc."
    homepage "https://example.com"
    license "MIT"
    links {
        source "https://github.com/example/alibi"
        issues "https://example.com/issues"
    }
    packages {
        npm "@example/alibi" {
            platforms x64-mingw-ucrt x86_64-linux x86_64-linux-musl arm64-darwin
        }
    }
  KDL

  NAMES = ["example-alibi-linux-x64-2.0.0-beta.1.tgz", "example-alibi-2.0.0-beta.1.tgz"].freeze

  def project(dir, kdl = KDL)
    root = FakeApp.write(dir, "alibi")
    File.write(File.join(root, "fledge.kdl"), kdl)
    root
  end

  # The packages of an app folder made by hand, which every system can
  # write: the platform's, and the main one.
  def written(dir, root, platform: LINUX, log: nil, files: {})
    folder = File.join(dir, platform.to_s, "Alibi-#{platform}")
    { platform.executable("Alibi") => "launcher", "app/main.rb" => "" }.merge(files).each do |path, content|
      full = File.join(folder, path)
      FileUtils.mkdir_p(File.dirname(full))
      File.write(full, content)
    end
    Fledge::Packages.for(Fledge::App.at(root), platform, log:).write(folder, work: dir, glibc: nil)
  end

  # The entries of the package at +path+: each one's header and bytes, by name.
  def entries(path)
    found = {}
    Zlib::GzipReader.open(path) do |gzip|
      Gem::Package::TarReader.new(gzip) { |tar| tar.each { |entry| found[entry.full_name] = [entry.header, entry.read.to_s] } }
    end
    found
  end

  def json(held)
    JSON.parse(held.fetch("package/package.json").last)
  end

  def test_a_build_writes_the_platforms_package_and_the_main_one_beside_the_archive
    unix!
    Dir.mktmpdir do |dir|
      assembly = Fledge::Assembly.new(app: Fledge::App.at(project(dir)), platform: LINUX, runtime: FakeRuntime.write(dir, LINUX), out: File.join(dir, "dist"))
      assembly.call

      assert_equal NAMES.map { |name| File.join(dir, "dist", name) }, assembly.beside_archive
      held = entries(assembly.beside_archive.first)
      assert_includes held.keys, "package/app/Alibi"
      assert_includes held.keys, "package/app/fledge.cfg"
      assert_equal 0o755, held.fetch("package/app/Alibi").first.mode
    end
  end

  def test_the_platforms_package_is_installed_on_its_platform_alone
    Dir.mktmpdir do |dir|
      root = project(dir)

      manifest = json(entries(written(dir, root).first))

      expected = {
        "name" => "@example/alibi-linux-x64",
        "version" => "2.0.0-beta.1",
        "description" => "Checks alibis",
        "license" => "MIT",
        "homepage" => "https://example.com",
        "repository" => { "type" => "git", "url" => "https://github.com/example/alibi" },
        "os" => ["linux"],
        "cpu" => ["x64"],
        "libc" => ["glibc"],
        "preferUnplugged" => true,
      }
      assert_equal expected, manifest
    end
  end

  def test_each_platform_has_its_package
    Dir.mktmpdir do |dir|
      root = project(dir)

      manifests = [MUSL, MACOS, WINDOWS].map { |platform| json(entries(written(dir, root, platform:).first)).values_at("name", "os", "cpu", "libc") }

      assert_equal [
        ["@example/alibi-linux-x64-musl", ["linux"], ["x64"], ["musl"]],
        ["@example/alibi-darwin-arm64", ["darwin"], ["arm64"], nil],
        ["@example/alibi-win32-x64", ["win32"], ["x64"], nil],
      ], manifests
    end
  end

  def test_the_main_package_lists_every_platform_and_holds_the_commands_and_readme
    Dir.mktmpdir do |dir|
      root = project(dir)
      File.binwrite(File.join(root, "README.md"), "# Alibi\r\n")

      held = entries(written(dir, root).last)

      assert_equal %w[package/README.md package/bin/alibi.js package/package.json], held.keys.sort
      manifest = json(held)
      assert_equal ["@example/alibi", "Example, Inc.", { "url" => "https://example.com/issues" }, { "alibi" => "bin/alibi.js" }],
        manifest.values_at("name", "author", "bugs", "bin")
      assert_equal %w[darwin-arm64 linux-x64 linux-x64-musl win32-x64].to_h { |name| ["@example/alibi-#{name}", "2.0.0-beta.1"] },
        manifest.fetch("optionalDependencies")
      assert_equal "# Alibi\n", held.fetch("package/README.md").last
      assert_equal 0o755, held.fetch("package/bin/alibi.js").first.mode
    end
  end

  def test_the_main_package_is_the_same_bytes_on_every_platform
    Dir.mktmpdir do |dir|
      root = project(dir)

      mains = [LINUX, MUSL, MACOS, WINDOWS].map { |platform| File.binread(written(dir, root, platform:).last) }

      assert_equal 1, mains.uniq.size
      # Neither a time nor a system of the computer that wrote it.
      assert_equal Fledge::Packages::Npm::Tarball::TIME, mains.first[4, 4].unpack1("V")
      assert_equal 255, mains.first.getbyte(9)
    end
  end

  def test_a_long_path_is_split_between_the_folders_and_the_name_and_a_name_beyond_ascii_is_kept
    Dir.mktmpdir do |dir|
      long = "app/#{'a' * 60}/#{'b' * 60}/ünï.rb"

      held = entries(written(dir, project(dir), files: { long => "x" }).first)

      assert_includes held.keys.map { |name| name.dup.force_encoding(Encoding::UTF_8) }, "package/app/#{long}"
    end
  end

  def test_a_name_too_long_for_a_tar_header_is_refused
    Dir.mktmpdir do |dir|
      error = assert_raises(Fledge::Error) { written(dir, project(dir), files: { "app/#{'a' * 120}" => "x" }) }

      assert_match(/is too long a path for a package for npm/, error.message)
    end
  end

  def test_a_gitignore_is_warned_of
    Dir.mktmpdir do |dir|
      log = StringIO.new

      written(dir, project(dir), log:, files: { "app/.gitignore" => "x", "app/b/.gitignore" => "x" })

      assert_equal "fledge build: warning: the app holds app/.gitignore and 1 more, and npm renames each .gitignore to .npmignore as it installs a package\n",
        log.string
    end
  end

  def refusal(root, platform: LINUX)
    assert_raises(Fledge::Error) { Fledge::Packages.for(Fledge::App.at(root), platform).check }.message
  end

  def test_a_platforms_list_that_lacks_the_builds_platform_is_refused_with_what_to_write
    Dir.mktmpdir do |dir|
      root = project(dir, "packages { npm \"alibi\" { platforms arm64-darwin } }\n")

      assert_match(/fledge\.kdl: packages: npm's platforms lacks x86_64-linux.*platforms arm64-darwin x86_64-linux\z/, refusal(root))
    end
  end

  def test_a_version_or_a_name_npm_cannot_take_is_refused
    Dir.mktmpdir do |dir|
      root = project(dir, "version \"1.2.3.4\"\npackages { npm \"alibi\" { platforms x86_64-linux } }\n")

      assert_match(/fledge\.kdl: packages: npm can't take version "1\.2\.3\.4"/, refusal(root))
      assert_empty Fledge::Packages.for(Fledge::App.at(root), LINUX).file_patterns
    end
    Dir.mktmpdir do |dir|
      root = project(dir, "packages { npm \"#{'a' * 206}\" { platforms x86_64-linux } }\n")

      assert_match(/npm takes a package's name of 214 characters/, refusal(root))
    end
  end

  def test_a_command_that_is_not_one_word_is_refused_for_npm_too
    Dir.mktmpdir do |dir|
      root = project(dir, "name \"Kitchen Timer\"\npackages { npm \"alibi\" { platforms x86_64-linux } }\n")

      assert_match(/Kitchen Timer.*one word/, refusal(root))
    end
  end

  # npm limits a name to 214 characters, and the musl package's name is the
  # longest here, 15 characters more than the main one's.
  def test_the_limit_on_a_name_counts_the_longest_platforms_package
    Dir.mktmpdir do |dir|
      root = project(dir, "packages { npm \"#{'a' * 199}\" { platforms x86_64-linux x86_64-linux-musl } }\n")

      Fledge::Packages.for(Fledge::App.at(root), LINUX).check

      File.write(File.join(root, "fledge.kdl"), "packages { npm \"#{'a' * 200}\" { platforms x86_64-linux x86_64-linux-musl } }\n")
      assert_match(/npm takes a package's name of 214 characters/, refusal(root))
    end
  end

  def test_one_gitignore_is_warned_of_alone_and_none_not_at_all
    Dir.mktmpdir do |dir|
      root = project(dir)
      one, none = StringIO.new, StringIO.new

      written(dir, root, log: one, files: { "app/.gitignore" => "x" })
      written(dir, root, platform: MACOS, log: none)

      assert_equal ["fledge build: warning: the app holds app/.gitignore, and npm renames each .gitignore to .npmignore as it installs a package\n", ""],
        [one.string, none.string]
    end
  end

  def test_the_packages_are_written_with_nowhere_to_warn
    Dir.mktmpdir do |dir|
      root = project(dir)
      folder = File.join(dir, "Alibi-x86_64-linux")
      FileUtils.mkdir_p(folder)
      File.write(File.join(folder, ".gitignore"), "x")

      paths = Fledge::Packages.for(Fledge::App.at(root), LINUX).write(folder, work: dir, glibc: nil)

      assert_equal NAMES, paths.map { |path| File.basename(path) }
    end
  end

  def test_a_readme_that_is_not_utf8_is_refused_before_anything_is_compiled
    Dir.mktmpdir do |dir|
      root = project(dir)
      File.binwrite(File.join(root, "README.md"), "\xFF")

      assert_match(/fledge\.kdl: packages: README\.md .*UTF-8/, refusal(root))
    end
  end

  def test_the_readme_is_read_as_utf8_whatever_the_computers_encoding_and_every_line_ends_alike
    Dir.mktmpdir do |dir|
      root = project(dir)
      File.binwrite(File.join(root, "README.md"), "# Alibi é\r\n\r\nYes\r\n")
      default = Encoding.default_external
      verbose, $VERBOSE = $VERBOSE, nil
      begin
        Encoding.default_external = Encoding::US_ASCII

        page = entries(written(dir, root).last).fetch("package/README.md").last

        assert_equal "# Alibi é\n\nYes\n".b, page.b
      ensure
        Encoding.default_external = default
        $VERBOSE = verbose
      end
    end
  end

  def test_a_manifest_lists_only_what_the_project_says
    Dir.mktmpdir do |dir|
      root = project(dir, "packages { npm \"alibi\" { platforms arm64-darwin } }\n")

      platform, main = written(dir, root, platform: MACOS).map { |path| json(entries(path)).keys }

      assert_equal [
        %w[name version os cpu preferUnplugged],
        %w[name version bin optionalDependencies],
      ], [platform, main]
    end
  end

  def test_each_file_of_the_main_package_can_be_read_and_its_commands_run
    Dir.mktmpdir do |dir|
      root = project(dir)
      File.write(File.join(root, "README.md"), "# Alibi\n")

      modes = entries(written(dir, root).last).transform_values { |header, _| header.mode }

      assert_equal({ "package/package.json" => 0o644, "package/README.md" => 0o644, "package/bin/alibi.js" => 0o755 }, modes)
    end
  end

  # The script's text holds the program it starts and the platforms'
  # packages; test/integration/built_app_test.rb runs it with Node.
  def test_a_command_is_a_script_that_knows_its_program_and_each_platforms_package
    Dir.mktmpdir do |dir|
      script = entries(written(dir, project(dir)).last).fetch("package/bin/alibi.js").last

      packages = %w[darwin-arm64 linux-x64 linux-x64-musl win32-x64].to_h { |name| [name, "@example/alibi-#{name}"] }
      assert script.start_with?("#!/usr/bin/env node\n// Written by fledge build: starts the app with the words it was given.\n\"use strict\";\n"), script
      assert_includes script, "const { spawn } = require(\"node:child_process\");\nconst path = require(\"node:path\");\n"
      constants = script.lines.grep(/\Aconst (command|file|packages) = /).to_h { |line| line.delete_prefix("const ").chomp(";\n").split(" = ", 2) }
      assert_equal({ "command" => "alibi", "file" => "Alibi" }, constants.except("packages").transform_values { |value| JSON.parse(value) })
      assert_equal packages, JSON.parse(constants.fetch("packages"))
      assert_includes script, "const name = packages[platform()]"
    end
  end

  # The header of each entry of a package that holds +paths+ alone, by the
  # entry's whole name.
  def headers(dir, *paths)
    path = File.join(dir, "held.tgz")
    Fledge::Packages::Npm::Tarball.new(path).write(paths.map { |name| Fledge::Packages::PackedFile.of(name, "x") })
    entries(path).transform_values(&:first)
  end

  # Every entry is under package/, 8 bytes.
  def test_a_tar_header_holds_100_bytes_of_name_and_155_of_folders_before_it
    Dir.mktmpdir do |dir|
      whole = "a/#{'b' * 90}"
      split = "#{'d' * 147}/f"

      found = headers(dir, whole, split)

      assert_equal ["package/#{whole}", "package/#{split}"], found.keys
      assert_equal [["", "package/#{whole}"], ["package/#{'d' * 147}", "f"]], found.values.map { |header| [header.prefix, header.name] }
      assert_raises(Fledge::Error) { headers(dir, "#{'d' * 148}/f") }
    end
  end

  # The time npm pack records, and the two empty blocks that end a tar.
  def test_a_package_records_npms_time_and_ends_as_a_tar_ends
    Dir.mktmpdir do |dir|
      header = headers(dir, "a").fetch("package/a")
      tar = Zlib::GzipReader.open(File.join(dir, "held.tgz")) { |gzip| gzip.read.b }

      assert_equal 499_162_500, header.mtime
      assert_equal [0, "\0".b * 1024], [tar.bytesize % 512, tar.byteslice(-1024, 1024)]
    end
  end
end
