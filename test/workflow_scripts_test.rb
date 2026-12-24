# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/ruby_source"

# A workflow that runs one of .github/scripts by its path, not through sh
# or bash, needs git to keep it executable: on a runner, a checkout sets
# a file's mode from the tree, and a script without its x bit stops the
# step with "Permission denied", which only CI would show.
class WorkflowScriptsTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def test_every_script_a_workflow_runs_by_its_path_is_executable_in_git
    run = Dir[File.join(ROOT, ".github/workflows/*.yml")].flat_map { |file| commands(File.read(file)) }.uniq

    refute_empty run
    assert_includes run, ".github/scripts/deliver.sh"
    assert_empty run.reject { |path| modes.fetch(path, "missing") == "100755" }, "not tracked as 100755"
  end

  # CI starts a script with nothing of Fledge loaded, where a test's
  # process has all of it, so only this shows a part of Fledge that a
  # script uses and doesn't load.
  def test_every_ruby_script_a_workflow_runs_loads_the_parts_of_fledge_it_uses
    assert_includes ruby_scripts, "tasks/release_files.rb"
    assert_empty ruby_scripts.flat_map { |script| unloaded(script) }
  end

  # The Ruby scripts that the workflows, or their shell scripts, name.
  private def ruby_scripts
    @ruby_scripts ||= Dir[File.join(ROOT, ".github/{workflows/*.yml,scripts/*.sh}")]
      .flat_map { |file| File.readlines(file).reject { |line| line.lstrip.start_with?("#") } }
      .flat_map { |line| line.scan(%r{(?:tasks|\.github/scripts)/[\w./-]+\.rb\b}) }.uniq.sort
  end

  # Each reference to a part of Fledge in the files that +script+ loads,
  # where none of those files defines that part.
  private def unloaded(script)
    files = RubySource.loaded_by(File.join(ROOT, script), sources).map { |path| sources[path] }
    loaded = files.flat_map(&:definitions).to_set
    files.flat_map do |source|
      source.references.filter_map do |reference|
        part = reference.candidates.find { |name| parts.include?(name) }
        "#{script} doesn't load #{part}, which #{source.path.delete_prefix("#{ROOT}/")}:#{reference.line} uses" if part && !loaded.include?(part)
      end
    end
  end

  private def parts
    @parts ||= Dir[File.join(ROOT, "lib/**/*.rb")].flat_map { |path| sources[path].definitions }.to_set
  end

  private def sources
    @sources ||= Hash.new { |read, path| read[path] = RubySource.new(path, library: File.join(ROOT, "lib")) }
  end

  private def commands(text)
    text.each_line.reject { |line| line.lstrip.start_with?("#") }
      .flat_map { |line| line.scan(%r{(?<![\w/.-])(?<!sh |bash )(\.github/scripts/[\w.-]+\.sh)\b}).flatten }
  end

  private def modes
    @modes ||= IO.popen(["git", "ls-files", "-s", "-z", "--", ".github/scripts"], chdir: ROOT, &:read).split("\0")
      .to_h { |entry| entry.split("\t").then { |meta, path| [path, meta.split.first] } }
  end
end
