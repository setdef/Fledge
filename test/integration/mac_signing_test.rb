# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/binaries"

# Signing with a timestamp when Apple's timestamp server does not answer. CI's
# signed build once failed with codesign's "A timestamp was expected but was not
# found." (run 42126058497, attempt 1) and passed
# when run again; VS Code and Defold sign again after a wait when
# codesign's output says so, and so does Fledge::MacSigning. Apple's
# server cannot be made to fail on demand, so a codesign placed first on
# +PATH+ fails as the runner's did for as many runs as a test asks, then
# runs the real codesign, which signs ad hoc, and the real
# Fledge::Command runs both.
class MacSigningTest < Minitest::Test
  # A codesign that counts its runs that sign in COUNT, fails with FAILURE for the
  # first FAILS of them, as codesign does, naming the file, and otherwise
  # is /usr/bin/codesign.
  CODESIGN = <<~SH
    #!/bin/sh
    if [ "$1" = "--verify" ]; then exec /usr/bin/codesign "$@"; fi
    count=$(( $(cat "$COUNT" 2>/dev/null || echo 0) + 1 ))
    echo "$count" > "$COUNT"
    if [ "$count" -le "$FAILS" ]; then
      for file; do :; done
      echo "$file: $FAILURE" >&2
      exit 1
    fi
    exec /usr/bin/codesign "$@"
  SH

  MISSING = "A timestamp was expected but was not found."
  UNAVAILABLE = "The timestamp service is not available."

  def setup
    skip "codesign is macOS's" unless RUBY_PLATFORM.include?("darwin")
  end

  def test_a_timestamp_server_that_does_not_answer_is_asked_again_until_the_code_is_signed
    [MISSING, UNAVAILABLE].each do |failure|
      with_codesign(fails: 2, failure:) do |dir, runs|
        program = macho(dir)

        Fledge::MacSigning.new("-", waits: [0, 0, 0]).sign_folder(dir)

        assert_equal 3, runs.call, failure
        assert_match(/flags=\S*\(adhoc,runtime\)/, Fledge::Command.run("/usr/bin/codesign", "-dv", program, install: ""))
      end
    end
  end

  # The image Fledge::Dmg writes, signed as fledge build --sign signs it.
  def test_a_disk_image_is_signed_again_too
    with_codesign(fails: 1, failure: UNAVAILABLE) do |dir, runs|
      bundle = File.join(dir, "A.app")
      FileUtils.mkdir_p(File.join(bundle, "Contents"))
      File.write(File.join(bundle, "Contents", "Info.plist"), "<plist/>")
      image = File.join(File.dirname(dir), "A.dmg")

      Fledge::Dmg.write(bundle, name: "A", to: image, signing: Fledge::MacSigning.new("-", waits: [0]))

      assert_equal 2, runs.call
      assert_includes Fledge::Command.run("/usr/bin/codesign", "-dv", image, install: ""), "Signature=adhoc"
    end
  end

  def test_a_server_still_silent_after_every_wait_fails_the_build_with_codesigns_words
    with_codesign(fails: 99, failure: MISSING) do |dir, runs|
      macho(dir)

      error = assert_raises(Fledge::Error) { Fledge::MacSigning.new("-", waits: [0, 0]).sign_folder(dir) }

      assert_includes error.message, MISSING
      assert_equal 3, runs.call
    end
  end

  # An identity the keychain lacks is the developer's to fix; asking
  # again would only delay saying so.
  def test_any_other_failure_is_not_tried_again
    with_codesign(fails: 1, failure: "no identity found") do |dir, runs|
      macho(dir)

      error = assert_raises(Fledge::Error) { Fledge::MacSigning.new("-", waits: [0, 0]).sign_folder(dir) }

      assert_includes error.message, "no identity found"
      assert_equal 1, runs.call
    end
  end

  # A project's link can lead to a file that the app doesn't have, or to one of
  # the computer's. macOS runs such an app all the same.
  def test_a_bundle_with_a_link_that_leads_out_of_it_or_nowhere_is_signed_and_the_link_is_told
    { "gone" => "node_modules/tool", "words" => "/usr/share/dict/words" }.each do |name, target|
      said = warnings_of_a_bundle(name, target)

      assert_includes said, "  Links.app/Contents/Resources/#{name} leads to #{target}\n"
      assert_equal 1, said.scan("warning").size
    end
    assert_empty warnings_of_a_bundle("fine", "../MacOS/program")
  end

  # codesign accepts a link by a whole path into what every Mac has.
  def test_a_link_that_codesign_accepts_is_not_told_beside_one_that_it_refuses
    assert_empty warnings_of_a_bundle("fonts", "/System/Library/Fonts")

    said = warnings_of_a_bundle("words", "/usr/share/dict/words", "fonts" => "/System/Library/Fonts", "shared" => "/Library/Fonts")

    assert_includes said, "  Links.app/Contents/Resources/words leads to /usr/share/dict/words\n"
    refute_includes said, "/Fonts"
  end

  # codesign gives the path of a link to a file that the signature leaves out.
  def test_a_link_that_codesign_refuses_for_another_reason_is_told_in_its_words
    said = warnings_of_a_bundle("list", "../Info.plist")

    assert_match(%r{codesign refuses Links\.app, which it signed:\n.*invalid destination for symbolic link in bundle\n  file modified: .*Resources/list\n}, said)
  end

  # What is said of a bundle with a link +name+ to +target+ as it is signed,
  # once its program was found to run.
  private def warnings_of_a_bundle(name, target, others = {})
    Dir.mktmpdir do |dir|
      bundle = File.join(dir, "Links.app")
      FileUtils.mkdir_p(%w[MacOS Resources].map { |folder| File.join(bundle, "Contents", folder) })
      program = File.join(bundle, "Contents", "MacOS", "program")
      FileUtils.cp("/usr/bin/true", program)
      File.write(File.join(bundle, "Contents", "Info.plist"), Fledge::PropertyList.dump("CFBundleExecutable" => "program", "CFBundleIdentifier" => "com.example.links"))
      { name => target, **others }.each { |link, to| File.symlink(to, File.join(bundle, "Contents", "Resources", link)) }
      log = StringIO.new

      Fledge::MacSigning.new("-", log:).sign_bundle(bundle, identifier: "com.example.links")

      assert system(program)
      log.string
    end
  end

  private def macho(dir)
    File.join(dir, "program").tap { |path| File.binwrite(path, Binaries.macho(minos: "15.0")) }
  end

  private def with_codesign(fails:, failure:)
    Dir.mktmpdir do |root|
      bin = File.join(root, "bin")
      dir = File.join(root, "app")
      FileUtils.mkdir_p([bin, dir])
      File.write(File.join(bin, "codesign"), CODESIGN)
      File.chmod(0o755, File.join(bin, "codesign"))
      count = File.join(root, "count")
      saved = ENV.to_h.slice("PATH", "COUNT", "FAILS", "FAILURE")
      ENV.update("PATH" => "#{bin}:#{ENV.fetch('PATH')}", "COUNT" => count, "FAILS" => fails.to_s, "FAILURE" => failure)
      begin
        yield dir, -> { File.read(count).to_i }
      ensure
        %w[PATH COUNT FAILS FAILURE].each { |key| ENV[key] = saved[key] }
      end
    end
  end
end
