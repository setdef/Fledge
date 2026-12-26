# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"

# Fledge::SignCommand, a Windows app signed by its developer's own
# command (fledge build --sign-command): the command line it
# builds. test/integration/sign_command_signer_test.rb runs the stand-in
# signer of test/support/stand_in_signer.rb on an app's files, and
# test/integration/windows_signed_build_test.rb through a whole build on
# Windows.
class SignCommandTest < Minitest::Test
  # The path, quoted, goes where %1 is, bare or in quotes, as Tauri's
  # signCommand and NSIS's !finalize write it, or after the command.
  def test_the_path_goes_in_place_of_percent_one_or_after_the_command
    path = Fledge::Nsis.host_path("Hello Window/Hello Window.exe")
    {
      "signtool sign /fd sha256 %1" => "signtool sign /fd sha256 \"#{path}\"",
      "signtool sign \"%1\" /v" => "signtool sign \"#{path}\" /v",
      "sign.cmd" => "sign.cmd \"#{path}\"",
      "  sign.cmd  " => "sign.cmd \"#{path}\"",
    }.each do |command, line|
      assert_equal line, Fledge::SignCommand.new(command).line("Hello Window/Hello Window.exe"), command
    end
  end

  # makensis fills in %1 itself, with the uninstaller and then the setup
  # program; Fledge gives it the command with %1 in quotes.
  def test_makensis_gets_the_command_with_percent_one_quoted
    assert_equal 'jsign --alias code "%1"', Fledge::SignCommand.new("jsign --alias code %1").command_line
    assert_equal 'sign.cmd "%1"', Fledge::SignCommand.new("sign.cmd").command_line
  end

  def test_percent_one_may_follow_other_words_in_the_same_argument
    assert_equal "sign --in=\"#{Fledge::Nsis.host_path('A.exe')}\"", Fledge::SignCommand.new("sign --in=\"%1\"").line("A.exe")
  end

  # The quotes around the path would end the developer's, and leave what is
  # in the file's name outside any, where cmd.exe runs what follows an &.
  def test_percent_one_inside_a_longer_quoted_string_is_refused
    ["cmd /c \"sign.cmd %1\"", "sign \"/path/%1\"", "sign \"%1.sig\"", "sign \"%1"].each do |command|
      error = assert_raises(Fledge::Error, command) { Fledge::SignCommand.new(command) }
      assert_equal "--sign-command has %1 inside a longer quoted string, where the quotes around a file's path would end yours; " \
        "write %1 as a word of its own, or quoted by itself", error.message
    end
    assert_equal "a \"b c\" ^\" \"%1\"", Fledge::SignCommand.new("a \"b c\" ^\" %1").command_line
  end

  # cmd.exe expands %NAME% inside quotes too, so a file whose name holds a
  # % is refused before the command signs any file.
  def test_a_name_cmd_would_change_is_refused_by_name_before_any_file_is_signed
    Dir.mktmpdir do |dir|
      names = ["a.exe", "%PATH%.dll"]
      names.each { |name| File.binwrite(File.join(dir, name), Binaries.pe(needed: %w[KERNEL32.dll])) }

      error = assert_raises(Fledge::Error) { Fledge::SignCommand.new("this-command-does-not-exist").sign_folder(dir) }

      assert_equal "the signing command can't be given #{File.join(dir, '%PATH%.dll')}: cmd.exe would expand the % in its name. " \
        "Rename it, or what it is in.", error.message
    end
  end

  def test_a_name_with_a_quote_or_a_line_break_is_refused
    signing = Fledge::SignCommand.new("sign.cmd")
    ["a\"b.dll", "a\nb.dll"].each do |name|
      assert_match(/its name holds a quote or a line break/, assert_raises(Fledge::Error) { signing.line(name) }.message, name.inspect)
    end
  end

  def test_a_blank_command_is_refused
    error = assert_raises(Fledge::Error) { Fledge::SignCommand.new("  ") }
    assert_equal "--sign-command needs a command to run, such as: signtool sign /fd sha256 ... %1", error.message
  end

  def test_signing_selects_the_command_for_windows
    assert_instance_of Fledge::SignCommand, Fledge::Signing.for(Fledge::Platform.find("x64-mingw-ucrt"), nil, command: "sign.cmd")
    assert_instance_of Fledge::SignCommand, Fledge::Signing.for(Fledge::Platform.find("aarch64-mingw-ucrt"), nil, command: "sign.cmd")
  end
end
