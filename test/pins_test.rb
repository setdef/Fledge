# frozen_string_literal: true

require_relative "test_helper"
require "tmpdir"
require_relative "../tasks/pins"
require_relative "../tasks/step_inputs"

# The two files of pins, read as one mapping.
class PinsTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def checkout(files)
    Dir.mktmpdir do |root|
      files.each do |path, text|
        FileUtils.mkdir_p(File.dirname(File.join(root, path)))
        File.write(File.join(root, path), text)
      end
      yield root
    end
  end

  def test_the_pins_of_both_files_are_one_mapping_and_each_key_has_its_file
    checkout("runtime/sources.yml" => "ruby:\n  version: 1\n", ".config/ci-pins.yml" => "mise:\n  version: 2\n") do |root|
      assert_equal({ "ruby" => { "version" => 1 }, "mise" => { "version" => 2 } }, Pins.load(root))
      assert_equal [".config/ci-pins.yml", "runtime/sources.yml"], [Pins.file_of(root, "mise"), Pins.file_of(root, "ruby")]
    end
  end

  def test_a_key_pinned_in_both_files_is_refused
    checkout("runtime/sources.yml" => "mise:\n  version: 1\n", ".config/ci-pins.yml" => "mise:\n  version: 2\n") do |root|
      error = assert_raises(ArgumentError) { Pins.load(root) }
      assert_equal "mise is pinned in two of runtime/sources.yml and .config/ci-pins.yml", error.message
    end
  end

  def test_a_checkout_without_the_ci_pins_reads_the_runtimes_pins_alone
    checkout("runtime/sources.yml" => "ruby:\n  version: 1\n") do |root|
      assert_equal({ "ruby" => { "version" => 1 } }, Pins.load(root))
    end
  end

  # A move of a pin of CI's builds no runtime: no runtime's key, and no
  # input of the runtimes' check of ci.yml, reads the file.
  def test_no_runtime_reads_the_pins_of_ci
    globs = [*RuntimeBuilder::Key::INPUTS.values.flatten, *StepInputs::RUNTIME]
    flags = File::FNM_PATHNAME | File::FNM_EXTGLOB | File::FNM_DOTMATCH

    assert_empty globs.select { |glob| File.fnmatch?(glob, Pins::FILES.last, flags) }
    assert_equal %w[x86_64-linux-musl aarch64-linux-musl], Pins.load(ROOT).fetch("mise").fetch("hosts").keys
  end
end
