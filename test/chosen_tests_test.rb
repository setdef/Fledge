# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/chosen_tests"
require_relative "../tasks/misses"

# Which unit test files the check before a push runs for a change
# (tasks/chosen_tests.rb), in a repository of a few files.
class ChosenTestsTest < Minitest::Test
  FILES = {
    "lib/fledge/sbom.rb" => "",
    "lib/fledge/new.rb" => "",
    "lib/fledge/templates/entitlements.plist" => "",
    "tasks/reader.rb" => "",
    "tasks/audit.rb" => "require_relative \"reader\"\n",
    "tasks/audit_page.rb" => "",
    "test/support/trees.rb" => "require_relative \"../../tasks/audit\"\n",
    "test/sbom_test.rb" => "",
    "test/build_test.rb" => "",
    "test/assembly_test.rb" => "",
    "test/audit_test.rb" => "require_relative \"support/trees\"\n",
    "test/page_test.rb" => "require_relative \"../tasks/audit_page\"\n",
    "test/plist_test.rb" => "File.read(\"lib/fledge/templates/entitlements.plist\")\n",
    "test/new_test.rb" => "require \"fledge/new\"\n",
    "test/integration/sbom_build_test.rb" => "",
  }.freeze

  RECORD = Misses::Record.parse(<<~YAML)
    lib/fledge/sbom.rb:
      misses: []
      tests: ["test/assembly_test.rb", "test/build_test.rb", "test/integration/sbom_build_test.rb", "test/gone_test.rb"]
  YAML

  # test/build_test.rb is slow on one system alone.
  DURATIONS = {
    "x64-mingw-ucrt" => { "test/build_test.rb" => ChosenTests::SLOW + 1, "test/sbom_test.rb" => ChosenTests::SLOW },
    "x86_64-linux" => { "test/build_test.rb" => 0.1 },
  }.freeze

  def chosen(*changed, durations: {})
    Dir.mktmpdir do |root|
      FILES.each do |path, text|
        FileUtils.mkdir_p(File.dirname(File.join(root, path)))
        File.write(File.join(root, path), text)
      end
      chosen = ChosenTests.new(root:, changed:, record: RECORD, durations:)
      [chosen.files, chosen.slow]
    end
  end

  def test_a_changed_file_of_lib_runs_the_test_named_for_it_first_then_those_the_record_lists
    assert_equal %w[test/sbom_test.rb test/assembly_test.rb test/build_test.rb], chosen("lib/fledge/sbom.rb").first
  end

  def test_a_changed_unit_test_file_runs_first_and_an_integration_test_is_left_to_ci
    assert_equal %w[test/page_test.rb test/sbom_test.rb test/assembly_test.rb test/build_test.rb],
      chosen("lib/fledge/sbom.rb", "test/integration/sbom_build_test.rb", "test/page_test.rb").first
  end

  def test_another_file_runs_the_tests_that_mention_its_path_or_that_of_a_file_requiring_it
    assert_equal %w[test/audit_test.rb], chosen("tasks/reader.rb").first
    assert_equal %w[test/page_test.rb], chosen("tasks/audit_page.rb").first
    assert_equal %w[test/plist_test.rb], chosen("lib/fledge/templates/entitlements.plist").first
  end

  def test_a_file_of_lib_that_the_record_lacks_is_found_as_any_other_file_is
    assert_equal %w[test/new_test.rb], chosen("lib/fledge/new.rb").first
  end

  def test_a_change_that_no_test_reaches_runs_none
    assert_empty chosen("docs/reference/built-app.md").first
  end

  def test_a_file_slow_on_any_system_is_left_to_ci_on_every_system
    assert_equal [%w[test/sbom_test.rb test/assembly_test.rb], %w[test/build_test.rb]], chosen("lib/fledge/sbom.rb", durations: DURATIONS)
  end
end
