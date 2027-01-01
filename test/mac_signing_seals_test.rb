# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/recorded_commands"

# What a build says of a bundle that codesign refuses once the app is signed.
# test/integration/mac_signing_test.rb has the real codesign.
class MacSigningSealsTest < Minitest::Test
  include RecordedCommands

  STRICT = "invalid destination for symbolic link in bundle"
  BROKEN = "a sealed resource is missing or invalid\nfile modified: a"

  def setup
    @dir = Dir.mktmpdir
    @app = File.join(@dir, "A.app")
    @resources = FileUtils.mkdir_p(File.join(@app, "Contents/Resources")).first
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def link(name, target, at: @resources) = File.symlink(target, File.join(at, name))

  # The warnings about the app, and about +programs+ in it, when codesign
  # says +strict+ of each with its strict check, and +plain+ without.
  def warnings(*programs, strict: nil, plain: nil)
    answer = lambda do |*command|
      words = command.include?("--strict") ? strict : plain
      raise Fledge::Error, "codesign failed (pid 1 exit 1):\n#{command.last}: #{words}" if words
    end
    said = nil
    recording_commands(answer:) do
      said = Fledge::MacSigning::Seals.new(Fledge::MacSigning::Codesign.new(waits: [], teamless: false), @app).warnings([*programs, @app])
    end
    said
  end

  def test_a_link_that_leads_to_nothing_or_out_of_the_bundle_is_listed_with_where_it_leads
    File.write(File.join(@resources, "real"), "")
    { "gone" => "node_modules/tool", "chain" => "gone", "loop" => "loop", "up" => "../../..", "fine" => "real", "around" => ".." }.each { |name, to| link(name, to) }

    assert_equal [<<~TEXT.chomp], warnings(strict: STRICT)
      Apple may refuse to notarize the app, since codesign's strict check refuses a link that leads to nothing, or out of the bundle that it is in:
        A.app/Contents/Resources/chain leads to gone
        A.app/Contents/Resources/gone leads to node_modules/tool
        A.app/Contents/Resources/loop leads to loop
        A.app/Contents/Resources/up leads to ../../..
      If the app needs what a link leads to, put a copy of it in the link's place. Otherwise leave the link out of the app. If a gem has the link, do that in a copy of the gem, which your Gemfile takes with path:.
    TEXT
  end

  # It leads to another place on somebody else's Mac.
  def test_a_link_by_a_whole_path_leads_out_even_to_a_file_in_the_bundle
    File.write(File.join(@resources, "real"), "")
    link("whole", File.join(@resources, "real"))

    assert_includes warnings(strict: STRICT).first, "A.app/Contents/Resources/whole leads to "
  end

  # A link in an inner bundle is in the one around it too.
  def test_a_link_in_two_bundles_is_listed_once
    inner = FileUtils.mkdir_p(File.join(@resources, "B.app/Contents/MacOS")).first
    link("gone", "nowhere", at: inner)

    said = warnings(File.join(inner, "B"), strict: STRICT)

    assert_equal [1, 1], [said.size, said.first.scan("gone").size]
  end

  def test_a_bundle_refused_for_anything_else_has_codesigns_words
    link("fine", "..")

    assert_equal [<<~TEXT.chomp], warnings(strict: BROKEN, plain: BROKEN)
      Apple may refuse to notarize the app, since codesign refuses A.app, which it signed:
        #{@app}: a sealed resource is missing or invalid
        file modified: a
      If the app doesn't need what codesign refuses, leave it out of the app.
    TEXT
    assert_includes warnings(strict: STRICT).first, "  #{@app}: #{STRICT}\n"
  end

  def test_a_broken_seal_is_told_beside_a_link
    link("gone", "nowhere")

    links, seal = warnings(strict: STRICT, plain: BROKEN)

    assert_includes links, "gone leads to nowhere"
    assert_includes seal, "  file modified: a"
  end

  def test_a_bundle_that_codesign_accepts_needs_no_warning
    link("gone", "nowhere")

    assert_empty warnings
  end

  def test_a_name_that_could_turn_a_terminals_text_around_is_escaped
    link("gone", "a\u{202E}b")

    assert_includes warnings(strict: STRICT).first, 'gone leads to "a\u202Eb"'
  end
end
