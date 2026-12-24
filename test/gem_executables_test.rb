# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/gems"

# Fledge::GemExecutables writes the executables of an app's gems without
# running the target's Ruby. Each wrapper's text is GemWrapperTest's, and
# NativeBuildTest runs the ones a build writes on the runtime's Ruby.
class GemExecutablesTest < Minitest::Test
  PLAIN = "#!/usr/bin/env ruby\n"

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def gem(name, files:, executables:, link: nil)
    built = FakeGem.build(Dir.mktmpdir(name, @dir), name, files:, executables:)
    built = FakeGem.link(built, *link) if link
    Fledge::GemPackage.new(built.path)
  end

  def executables(*packages, windows: false)
    Fledge::GemExecutables.new(bin_dir: "ruby/bin", windows:).entries(packages)
  end

  def wrapper(gem, program, script = PLAIN)
    Fledge::GemWrapper.new(gem:, program:, script:)
  end

  def test_writes_a_wrapper_for_each_executable_a_program_can_run
    tool = gem("tool", executables: %w[tool tool-cli], files: { "exe/tool" => PLAIN, "exe/tool-cli" => "#!/usr/bin/env ruby -w\n" })

    entries = executables(tool)

    assert_equal %w[ruby/bin/tool ruby/bin/tool-cli], entries.map(&:path)
    assert_equal [wrapper("tool", "tool").text, wrapper("tool", "tool-cli", "#!/usr/bin/env ruby -w\n").text], entries.map(&:content)
    assert_equal [0o755, 0o755], entries.map(&:mode)
  end

  # RubyGems reads the names in a packed gem as BINARY strings, which
  # can't be joined with a path or a text that is UTF-8 and not ASCII.
  def test_names_outside_ascii_are_written_from_a_temporary_folder_named_outside_ascii
    tool = gem("nihon", executables: ["日本"], files: { "exe/日本" => PLAIN })
    kept = ENV.fetch("TMPDIR", nil)
    ENV["TMPDIR"] = File.join(@dir, "Prüfung").tap { |folder| Dir.mkdir(folder) }

    entries = executables(tool, windows: true)

    assert_equal ["ruby/bin/日本", "ruby/bin/日本.bat"], entries.map(&:path)
    assert_equal wrapper("nihon", "日本").text.b, entries.first.content.b
  ensure
    ENV["TMPDIR"] = kept
  end

  def test_an_app_for_windows_gets_a_batch_file_beside_each_wrapper
    tool = gem("tool", executables: %w[tool], files: { "exe/tool" => PLAIN })

    entries = executables(tool, windows: true)

    assert_equal %w[ruby/bin/tool ruby/bin/tool.bat], entries.map(&:path)
    assert_equal wrapper("tool", "tool").batch_file, entries.last.content
  end

  def test_an_executable_with_no_script_gets_no_wrapper
    tool = gem("tool", executables: %w[tool], files: { "exe/tool" => PLAIN })
    tool.spec.executables << "missing"

    assert_equal %w[ruby/bin/tool], executables(tool).map(&:path)
  end

  def test_a_gem_the_build_compiled_has_the_wrappers_of_the_gem_it_was_built_from
    tool = gem("tool", executables: %w[tool], files: { "exe/tool" => PLAIN })
    compiled = Fledge::CompiledGem.new(package: tool, built: [], extensions: [], extension_dir: "extensions/x", build_args: [], problems: [])

    assert_equal %w[ruby/bin/tool], executables(compiled).map(&:path)
  end

  # Most gems have no command, and unpacking each would take the build's
  # time for nothing: this one can't be unpacked at all.
  def test_a_gem_with_no_executable_is_not_unpacked
    tool = gem("tool", executables: [], files: { "lib/tool.rb" => "" }, link: ["lib/out.rb", "../../out.rb"])

    assert_empty executables(tool)
  end

  def test_a_script_that_is_a_link_is_read_through_it
    tool = gem("tool", executables: [], files: { "lib/real" => "#!/usr/bin/env ruby -w\n" }, link: ["exe/tool", "../lib/real"])
    tool.spec.executables = ["tool"]

    assert_equal [wrapper("tool", "tool", "#!/usr/bin/env ruby -w\n").text], executables(tool).map(&:content)
  end

  # As gem install and bundle install leave them: the last gem installed
  # writes over an earlier one's command of the same name.
  def test_the_last_of_two_gems_with_one_command_has_it
    first = gem("first", executables: %w[run], files: { "exe/run" => PLAIN })
    last = gem("last", executables: %w[run], files: { "exe/run" => PLAIN })

    assert_equal [wrapper("last", "run").text], executables(first, last).map(&:content)
  end

  def test_a_bin_folder_outside_the_gem_is_refused
    tool = gem("tool", executables: %w[tool], files: { "exe/tool" => PLAIN })
    tool.spec.bindir = "../elsewhere"

    error = assert_raises(Fledge::Error) { executables(tool) }

    assert_equal "gem tool's executable tool is outside the gem, in its bindir \"../elsewhere\"", error.message
  end
end
