# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# The lines .config/cutter.yml declares as stating Fledge's version.
# Cutter releases nothing while a file lacks the line its declaration
# describes, so a line rewrapped in an edit stops every release
# (issue 394). cutter lint finds such a line too, but no check of Fledge's
# runs it, so this test finds them by the rules of "Files that you list" in
# Cutter's docs/reference/version-files.md.
class VersionFilesTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  VERSION = /\d[0-9A-Za-z.+-]*/

  # The lines of each kind the settings file uses, by the texts around the
  # version.
  KINDS = {
    "version.rb" => [{ "before" => 'VERSION = "', "after" => '"' }],
    "Gemfile.lock" => [{ "before" => "    fledge (", "after" => ")" }, { "below" => "CHECKSUMS", "before" => "  fledge (", "after" => ")" }],
  }.freeze

  def test_every_declared_line_states_fledges_version
    declarations = YAML.safe_load_file(File.join(ROOT, ".config/cutter.yml")).fetch("version-files")
      .flat_map { |declaration| KINDS.fetch(declaration["kind"], [{}]).map { |line| declaration.merge(line) } }
    stated = declarations.to_h { |declaration| [declaration, version(declaration)] }

    refute_empty stated
    assert_empty stated.reject { |_, version| version == Fledge::VERSION },
      "Cutter releases nothing until each of these lines, or its declaration in .config/cutter.yml, states #{Fledge::VERSION}"
  end

  # The version on the first line that holds it between the declared
  # texts, or nil. An empty text after it means the version ends its line.
  private def version(declaration)
    before, after = declaration.values_at("before", "after")
    ending = after.empty? ? /$/ : Regexp.escape(after)
    lines = File.readlines(File.join(ROOT, declaration.fetch("path")), chomp: true)
    section(lines, declaration["below"]).filter_map { |line| line[/#{Regexp.escape(before)}(#{VERSION})#{ending}/, 1] }.first
  end

  # The lines after the first that starts with +below+, up to the next
  # with the same indentation and first character; every line without it.
  private def section(lines, below)
    return lines unless below

    start = lines.index { |line| line.lstrip.start_with?(below) } or return []
    boundary = lines[start][/\A\s*/] + below[0]
    lines.drop(start + 1).take_while { |line| !line.start_with?(boundary) }
  end
end
