# frozen_string_literal: true

require_relative "test_helper"
require "fledge/notary"

# What a build says of the log of a file that Apple didn't notarize.
# test/integration/notary_test.rb has it from notarytool.
class NotaryLogTest < Minitest::Test
  TOOL = "Cool App.app.zip/Cool App.app/Contents/Resources/app/tools.zip/bin/tool"

  def log(*issues, **said) = Fledge::Notary::Log.read(JSON.generate(said.merge(issues:)))

  def issue(path, severity: "error", **) = { path:, severity:, message: "The binary is not signed.", ** }

  # Yields a folder whose app has an archive.
  def in_folder
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "Cool App.app/Contents/Resources/app"))
      File.write(File.join(dir, "Cool App.app/Contents/Resources/app/tools.zip"), "zip")
      yield dir
    end
  end

  def test_each_issue_is_a_line_after_the_summary
    said = log(issue("a", docUrl: "https://example.com"), issue("b", severity: "warning"), statusSummary: "Errors")

    assert_equal ["Errors", "  error: a: The binary is not signed. https://example.com", "  warning: b: The binary is not signed."], said.issues
  end

  def test_an_archive_is_listed_once_by_its_path_in_the_folder
    in_folder do |dir|
      advice = log(issue(TOOL), issue("#{TOOL}2")).advice(dir)

      assert_equal 1, advice.size
      assert_equal 1, advice.first.scan("Cool App.app/Contents/Resources/app/tools.zip").size
    end
  end

  def test_a_warning_and_a_file_in_no_archive_need_no_advice
    in_folder do |dir|
      assert_empty log(issue(TOOL, severity: "warning"), issue("Cool App.app.zip/Cool App.app/Contents/Resources/app/tools.zip")).advice(dir)
    end
    assert_empty log(issue(TOOL)).advice(nil)
  end

  def test_what_is_no_log_says_nothing
    ["", "{}", "{\"issues\":null,\"statusSummary\":null}"].each do |json|
      assert_equal [[], []], Fledge::Notary::Log.read(json).then { |said| [said.issues, said.advice(Dir.tmpdir)] }, json
    end
  end
end
