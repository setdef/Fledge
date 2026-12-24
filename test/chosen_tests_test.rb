# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/chosen_tests"

# Which unit test files the check before a push runs for a change
# (tasks/chosen_tests.rb), in a repository of a few files.
class ChosenTestsTest < Minitest::Test
  FILES = {
    "lib/fledge/sbom.rb" => "",
    "lib/fledge/mac_signing.rb" => "",
    "lib/fledge/config/windows.rb" => "",
    "lib/fledge/bundle/groups.rb" => "class Groups\nend\n",
    "lib/fledge/bundle/selection.rb" => "Groups.read\n",
    "lib/fledge/templates/entitlements.plist" => "",
    "tasks/reader.rb" => "",
    "tasks/audit.rb" => "require_relative \"reader\"\n",
    "tasks/audit_page.rb" => "",
    "test/support/trees.rb" => "require_relative \"../../tasks/audit\"\n",
    "test/sbom_test.rb" => "",
    "test/build_test.rb" => "Fledge::Sbom.new\n",
    "test/assembly_test.rb" => "Fledge::Sbom.new\n",
    "test/audit_test.rb" => "require_relative \"support/trees\"\n",
    "test/page_test.rb" => "require_relative \"../tasks/audit_page\"\n",
    "test/plist_test.rb" => "File.read(\"lib/fledge/templates/entitlements.plist\")\n",
    "test/signing_test.rb" => "Fledge::MacSigning.new\n",
    "test/config_test.rb" => "Fledge::Config::Windows.new\n",
    "test/platform_test.rb" => "platform.windows? # Windows\n",
    "test/selection_test.rb" => "Fledge::Bundle::Selection.new\n",
    "test/integration/sbom_build_test.rb" => "",
  }.freeze

  # test/build_test.rb is slow on one system alone.
  DURATIONS = {
    "x64-mingw-ucrt" => { "test/build_test.rb" => ChosenTests::SLOW + 1, "test/sbom_test.rb" => ChosenTests::SLOW },
    "x86_64-linux" => { "test/build_test.rb" => 0.1 },
  }.freeze

  def chosen(*changed, added_or_removed: [], durations: {}, more: {})
    Dir.mktmpdir do |root|
      FILES.merge(more).each do |path, text|
        FileUtils.mkdir_p(File.dirname(File.join(root, path)))
        File.write(File.join(root, path), text)
      end
      chosen = ChosenTests.new(root:, changed:, added_or_removed:, durations:)
      [chosen.files, chosen.slow]
    end
  end

  # test/assembly_test.rb and test/build_test.rb name Fledge::Sbom.
  def test_a_changed_file_of_lib_runs_the_test_named_for_it_first_then_those_that_name_its_constant
    assert_equal %w[test/sbom_test.rb test/assembly_test.rb test/build_test.rb], chosen("lib/fledge/sbom.rb").first
  end

  def test_a_constant_is_found_whatever_its_capitals
    assert_equal %w[test/signing_test.rb], chosen("lib/fledge/mac_signing.rb").first
  end

  # Windows alone would be every test that says Windows.
  def test_a_constant_in_a_module_is_named_with_the_module
    assert_equal %w[test/config_test.rb], chosen("lib/fledge/config/windows.rb").first
  end

  # No test names Fledge::Bundle::Groups, and Selection uses Groups.
  def test_a_file_of_lib_whose_constant_no_test_names_runs_the_tests_of_the_files_that_use_it
    assert_equal %w[test/selection_test.rb], chosen("lib/fledge/bundle/groups.rb").first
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

  # A test that lists files of the repository holds a rule about a set of
  # them. A file that joins the set or leaves it can break the rule, and
  # nothing in the change need name the test.
  def test_a_file_added_or_removed_runs_the_tests_that_list_the_repositorys_files
    listings = [
      'Dir.glob("docs/**/*.md", base: ROOT)',
      'Dir[File.join(ROOT, ".github", "workflows", "*.yml")]',
      'Dir.children(File.join(__dir__, "fixtures"))',
      'Dir.each_child(SOURCES) { }; SOURCES = File.join(__dir__, "fixtures")',
      "Dir.entries(__dir__)",
      'Find.find(File.join(Fledge::MobileProject::TEMPLATES, "ios"))',
      'IO.popen(["git", "-C", ROOT, "ls-files"])',
      "LintFiles.shell(ROOT)",
      "TestTiers.files(:unit, ROOT)",
    ]
    files = listings.each_with_index.to_h { |listing, index| ["test/set#{index}_test.rb", "#{listing}\n"] }
    others = { "test/temporary_test.rb" => "Dir.children(@dir)\n", "test/root_test.rb" => "File.read(File.join(ROOT, \"a\"))\n" }

    assert_equal files.keys.sort, chosen("docs/a.md", added_or_removed: ["docs/a.md"], more: files.merge(others)).first.sort
    assert_empty chosen("docs/a.md", more: files).first
  end

  # A rule about the test files can also break with an edit to one, such
  # as a second class of one name.
  def test_an_edited_test_file_runs_the_tests_whose_set_is_the_test_files
    files = {
      "test/names_test.rb" => "Dir.glob(\"test/**/*_test.rb\", base: ROOT)\n",
      "test/tiers_test.rb" => "TestTiers.files(:unit, ROOT)\n",
      "test/pages_test.rb" => "Dir.glob(\"docs/**/*.md\", base: ROOT)\n",
    }

    assert_equal %w[test/sbom_test.rb test/names_test.rb test/tiers_test.rb],
      chosen("test/sbom_test.rb", more: files).first
    assert_equal %w[test/names_test.rb test/tiers_test.rb],
      chosen("test/integration/sbom_build_test.rb", more: files).first
  end

  # They are quick, so they come before the tests that only reach a changed
  # file, which the check's limit cuts first.
  def test_the_tests_that_list_files_run_before_those_that_only_reach_a_changed_file
    assert_equal %w[test/sbom_test.rb test/set_test.rb test/assembly_test.rb test/build_test.rb],
      chosen("lib/fledge/sbom.rb", added_or_removed: ["lib/fledge/sbom.rb"], more: { "test/set_test.rb" => "Dir.glob(\"*\", base: ROOT)\n" }).first
  end

  def test_a_change_that_no_test_reaches_runs_none
    assert_empty chosen("docs/reference/built-app.md").first
  end

  def test_a_file_slow_on_any_system_is_left_to_ci_on_every_system
    assert_equal [%w[test/sbom_test.rb test/assembly_test.rb], %w[test/build_test.rb]], chosen("lib/fledge/sbom.rb", durations: DURATIONS)
  end
end
