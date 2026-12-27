# frozen_string_literal: true

require_relative "test_helper"

class CarriedVersionsTest < Minitest::Test
  def locked(name, version)
    Fledge::LockedGem.new(name:, version:, platform: "ruby", remote: "https://rubygems.org/", sha256: nil, credentials: nil)
  end

  def advised(carried, gems, about)
    Fledge::CarriedVersions.new(carried, lockfile: "/work/app/Gemfile.lock").advised(Fledge::GemError.new("no good", gems: about), gems)
  end

  def test_a_gem_locked_at_another_version_than_the_runtimes_is_said_first_with_what_locks_it
    error = advised(%w[fiddle-1.1.9 json-3.2.0], [locked("fiddle", "1.1.8")], ["fiddle"])

    assert_instance_of Fledge::Error, error
    assert_equal "Fledge's Ruby carries fiddle at version 1.1.9, and /work/app/Gemfile.lock locks 1.1.8: run fledge bundle update fiddle to lock " \
      "1.1.9, then build again. Where the Gemfile pins fiddle, or that command locks another version, first write " \
      "gem \"fiddle\", \"1.1.9\" in the Gemfile.\nno good", error.message
  end

  def test_a_gem_is_known_by_what_a_message_calls_it_too
    error = advised(%w[fiddle-1.1.9], [locked("fiddle", "1.1.8")], ["fiddle 1.1.8"])

    assert_includes error.message, "carries fiddle at version 1.1.9"
  end

  def test_of_two_versions_carried_the_newest_is_the_one_to_lock
    error = advised(%w[json-2.9.0 json-2.10.0], [locked("json", "2.8.0")], ["json"])

    assert_includes error.message, "carries json at version 2.10.0,"
  end

  def test_nothing_is_added_for_a_gem_the_runtime_has_at_that_version_or_not_at_all
    gems = [locked("fiddle", "1.1.9"), locked("msgpack", "1.8.7")]

    assert_equal "no good", advised(%w[fiddle-1.1.9 fiddle-ext-1.0.0], gems, %w[fiddle msgpack]).message
  end

  def test_nothing_is_added_for_a_gem_the_error_is_not_about
    assert_equal "no good", advised(%w[fiddle-1.1.9], [locked("fiddle", "1.1.8")], ["msgpack"]).message
  end

  # bundle update can't move a gem of a folder to a version.
  def test_nothing_is_added_for_a_gem_from_no_gem_server
    gem = Fledge::PathGem.new(name: "fiddle", version: "1.1.8", folder: "/fiddle", app_path: "vendor/cache/fiddle", glob: "*.gemspec", inside: false)

    assert_equal "no good", advised(%w[fiddle-1.1.9], [gem], ["fiddle"]).message
  end
end
