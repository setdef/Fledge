# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/pin_watch"

# The files of a release that a pin takes whole, as outfit-rb/builds-dev
# names them (ruby-4.1.0-dev.x86_64_linux.tar.gz), and what a move of the
# pin to another release does to the Ruby they hold.
class PinWatchFileSetTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def files
    PinWatch::FileSet.from(YAML.safe_load_file(File.join(ROOT, "runtime/upstreams.yml")).fetch("watched").fetch("outfit"))
  end

  def test_an_upstream_with_no_files_has_none
    assert_nil PinWatch::FileSet.from("pins" => ["zlib"])
  end

  def test_a_file_is_what_its_name_says_it_is_apart_from_the_ruby_it_holds
    assert_equal "x86_64_linux.tar.gz", files.role("ruby-4.1.0-dev.x86_64_linux.tar.gz")
    assert_equal "x86_64_linux_optin.notices.txt", files.role("ruby-4.2.0.x86_64_linux_optin.notices.txt")
    assert_equal "ios.spdx.json", files.role("ruby-4.1.0-rc1.ios.spdx.json")
  end

  def test_a_name_the_pattern_does_not_read_is_an_error
    error = assert_raises(PinWatch::Error) { files.role("SHA256SUMS") }

    assert_includes error.message, "SHA256SUMS is no name of a file"
  end

  def test_the_names_of_a_pins_files_are_found_at_any_depth
    node = {
"version" => "0.1.0",
"platforms" => {
"x86_64-linux" => {
"default" => {
"url" => "https://example.com/v0.1.0/ruby-4.1.0-dev.x86_64_linux.tar.gz",
"sha256" => "ab",
"notices" => { "url" => "https://example.com/v0.1.0/ruby-4.1.0-dev.x86_64_linux.notices.txt", "sha256" => "cd" },
},
},
},
}

    assert_equal %w[ruby-4.1.0-dev.x86_64_linux.tar.gz ruby-4.1.0-dev.x86_64_linux.notices.txt], PinWatch::FileSet.names(node)
    assert_empty PinWatch::FileSet.names("0.1.0")
  end

  def test_sha256sums_lists_a_digest_for_each_name_as_sha256sum_writes_it
    body = "#{'ab' * 32}  ruby-4.1.0-dev.macos.tar.gz\n#{'cd' * 32} *ruby-4.1.0-dev.ios.tar.gz\nnot a line of it\n"

    assert_equal({ "ruby-4.1.0-dev.macos.tar.gz" => "ab" * 32, "ruby-4.1.0-dev.ios.tar.gz" => "cd" * 32 }, PinWatch::FileSet.sums(body, "https://example.com/SHA256SUMS"))
  end

  def test_a_sha256sums_that_lists_nothing_is_an_error
    error = assert_raises(PinWatch::Error) { PinWatch::FileSet.sums("<html>Not Found</html>", "https://example.com/SHA256SUMS") }

    assert_equal "https://example.com/SHA256SUMS lists no file with a SHA-256", error.message
  end

  def test_a_release_lacks_each_role_of_the_files_the_pin_holds_that_it_has_no_file_for
    held = %w[ruby-4.1.0-dev.macos.tar.gz ruby-4.1.0-dev.macos.spdx.json ruby-4.1.0-dev.ios.tar.gz]

    assert_empty files.lacking(held, %w[ruby-4.1.0-dev.ios.tar.gz ruby-4.2.0-dev.macos.tar.gz ruby-4.2.0-dev.macos.spdx.json SHA256SUMS])
    assert_equal %w[macos.spdx.json], files.lacking(held, %w[ruby-4.1.0-dev.ios.tar.gz ruby-4.1.0-dev.macos.tar.gz SHA256SUMS])
    assert_equal %w[macos.spdx.json ios.tar.gz], files.lacking(held, %w[ruby-4.1.0-dev.macos.tar.gz SHA256SUMS]), "in the order the pin holds them"
  end

  def test_a_release_with_no_sha256sums_lacks_it_too
    assert_equal %w[SHA256SUMS], files.lacking(%w[ruby-4.1.0-dev.ios.tar.gz], %w[ruby-4.1.0-dev.ios.tar.gz])
  end

  def test_the_file_that_stands_for_another_is_the_one_release_file_with_its_role
    names = %w[ruby-4.2.0-dev.macos.tar.gz ruby-4.2.0-dev.macos.spdx.json ruby-4.2.0-dev.ios.tar.gz]

    assert_equal "ruby-4.2.0-dev.macos.spdx.json", files.successor("ruby-4.1.0-dev.macos.spdx.json", names)
    assert_includes assert_raises(PinWatch::Error) { files.successor("ruby-4.1.0-dev.android.tar.gz", names) }.message, "0 files of the release have the role android.tar.gz"
    assert_includes assert_raises(PinWatch::Error) { files.successor("ruby-4.1.0-dev.ios.tar.gz", [*names, "ruby-4.2.1.ios.tar.gz"]) }.message, "2 files of the release have the role ios.tar.gz"
  end

  # A new minor version of Ruby is a breaking change to Fledge's users
  # (CONTRIBUTING.md, Semantic Versioning), and a new patch level or
  # release of the same minor is not.
  def test_a_move_that_changes_the_minor_version_of_ruby_in_any_file_is_breaking
    old = %w[ruby-4.1.0-dev.macos.tar.gz ruby-4.1.0-dev.ios.tar.gz]

    assert files.breaking?(old, %w[ruby-4.2.0-dev.macos.tar.gz ruby-4.2.0-dev.ios.tar.gz])
    assert files.breaking?(old, %w[ruby-4.1.0-dev.macos.tar.gz ruby-4.2.0-dev.ios.tar.gz]), "one platform's Ruby changing is enough"
    assert files.breaking?(old, %w[ruby-5.0.0.macos.tar.gz ruby-5.0.0.ios.tar.gz])
    refute files.breaking?(old, %w[ruby-4.1.0-dev.macos.tar.gz ruby-4.1.0-dev.ios.tar.gz])
    refute files.breaking?(old, %w[ruby-4.1.1.macos.tar.gz ruby-4.1.1.ios.tar.gz]), "a new teeny of the same minor is a plain entry"
    refute files.breaking?(old, %w[ruby-4.1.0.macos.tar.gz ruby-4.1.0.ios.tar.gz]), "so is the release of the version a development build is of"
  end

  def test_an_upstream_whose_entry_records_no_breaking_move_has_none
    plain = PinWatch::FileSet.from("files" => '\Aruby-(?<ruby>\d+\.\d+\.\d+)\.(?<role>.+)\z')

    refute plain.breaking?(%w[ruby-4.1.0.macos.tar.gz], %w[ruby-4.2.0.macos.tar.gz])
  end
end
