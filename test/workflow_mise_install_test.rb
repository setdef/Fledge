# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# mise installs only the tools on its command line, and refuses one whose
# depends are not installed, so a job that named ruby alone failed on
# macOS, where ruby depends on conda's tools (issue 346). A job names its
# tools to .github/scripts/mise-install.sh, which adds what each depends
# on from mise.toml, and only mise.toml lists those depends (issue 352).
# mise-action exports the tools' environment only after an install of
# its own, so it runs once before the script, exporting nothing, and once
# after it, installing nothing.
class WorkflowMiseInstallTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  SCRIPT = %r{(?:\A|\s)(?:checks/)?\.github/scripts/mise-install\.sh\b}

  def test_no_mise_action_step_installs_tools_by_name
    mise_actions.each do |where, step|
      refute step.fetch("with", {}).key?("install_args"), "#{where} has mise-action install tools by name"
    end
  end

  def test_no_step_runs_mise_install_but_the_script
    steps.each do |where, step|
      refute_match(/\bmise install\b/, step["run"].to_s, "#{where} runs mise install")
    end
  end

  def test_every_step_that_runs_the_script_sits_between_mise_actions_that_install_nothing
    installs = 0
    jobs.each do |where, job|
      list = job.fetch("steps", [])
      list.each_with_index do |step, index|
        next unless step["run"].to_s.match?(SCRIPT)

        installs += 1
        before = list[0...index].reverse.find { |other| mise_action?(other) }
        after = list[(index + 1)..].find { |other| mise_action?(other) }

        assert_equal({ "install" => false, "env" => false }, before&.fetch("with")&.slice("install", "env"), "#{where}: mise before the script")
        assert_equal false, after&.dig("with", "install"), "#{where}: no mise-action after the script exports its tools' environment"
        refute after.fetch("with").key?("env"), "#{where}: the mise-action after the script exports the tools' environment"
        assert_equal before["if"].to_s, step["if"].to_s, "#{where}: the script runs where mise does"
        assert_equal before["if"].to_s, after["if"].to_s, "#{where}: the environment is exported where the tools are installed"
      end
    end

    assert_operator installs, :>=, 18
  end

  def test_every_mise_action_step_that_installs_nothing_is_beside_the_script
    jobs.each do |where, job|
      list = job.fetch("steps", [])
      list.each_with_index do |step, index|
        next unless mise_action?(step) && step.dig("with", "install") == false

        neighbor = (step.dig("with", "env") == false) ? list[index + 1] : list[index - 1]

        assert_match SCRIPT, neighbor&.fetch("run", "").to_s, "#{where}: a mise-action step that installs nothing is not beside the script"
      end
    end
  end

  # Outfit's ruby brings no MSYS2, which compiles a gem's C on Windows, so
  # a Windows job that installs Ruby names the MSYS2 beside it, and the
  # Rust that compiles ferro-kdl, with LLVM's libclang on x64.
  def test_every_windows_job_outside_ci_installs_ruby_with_the_msys2
    fast = YAML.safe_load_file(File.join(ROOT, ".github", "workflows", "fast.yml"), aliases: true).dig("jobs", "unit-windows", "steps")
    spec = File.read(File.join(ROOT, ".github", "workflows", "ruby-spec.yml")).scan(/"os":"windows[^}]*\}/)

    assert(fast.any? { |step| step["run"].to_s.strip == ".github/scripts/mise-install.sh ruby http:msys2 rust http:llvm" })
    assert_equal 2, spec.size
    spec.each { |entry| assert_includes entry, '"mise":"ruby http:msys2 rust' }
  end

  private def mise_action?(step) = step["uses"].to_s.start_with?("jdx/mise-action@")

  private def mise_actions = steps.select { |_, step| mise_action?(step) }

  private def steps
    jobs.flat_map { |where, job| job.fetch("steps", []).map { |step| [where, step] } }
  end

  private def jobs
    Dir[File.join(ROOT, ".github", "workflows", "*.yml")].flat_map do |file|
      YAML.safe_load_file(file, aliases: true).fetch("jobs").map { |id, job| ["#{File.basename(file)} #{id}", job] }
    end
  end
end
