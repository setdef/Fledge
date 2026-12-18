# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/recorded_commands"

# Fledge::MobileProject::IOSFrameworkTools: the tools that finish an iOS
# project's frameworks run once for all of them, and several edits at a
# time, from commands recorded in place of Xcode's
# (test/support/recorded_commands.rb). What they make, with Xcode's
# tools, is test/integration/mobile_extensions_build_test.rb's.
class IOSFrameworkToolsTest < Minitest::Test
  include RecordedCommands

  EDIT = Fledge::MobileProject::IOSFrameworkTools::Edit

  # Xcode's install_name_tool is looked up on every run of xcrun's, which
  # was most of the time two hundred of them took.
  def test_install_name_tool_is_found_once_and_run_for_each_binary
    edits = [EDIT.new("a", "x/a.framework/a", "@rpath/a.framework/a"), EDIT.new("b", "x/b.framework/b", "@rpath/b.framework/b")]

    recorded = recording_commands(read: "/Xcode/bin/install_name_tool\n") { Fledge::MobileProject::IOSFrameworkTools.new.install_names(edits) }

    assert_equal [%w[xcrun --find install_name_tool]], recorded.reads
    assert_equal [
      %w[/Xcode/bin/install_name_tool -id @rpath/a.framework/a x/a.framework/a],
      %w[/Xcode/bin/install_name_tool -id @rpath/b.framework/b x/b.framework/b],
    ], recorded.runs.sort
  end

  def test_a_property_list_is_converted_in_place_by_one_plutil_for_all
    recorded = recording_commands { Fledge::MobileProject::IOSFrameworkTools.new.convert_plists(%w[a/Info.plist b/Info.plist c/Info.plist]) }

    assert_equal [%w[plutil -convert xml1 a/Info.plist b/Info.plist c/Info.plist]], recorded.runs
  end

  def test_xcodebuild_writes_each_xcframework_from_its_slices
    packs = %w[a b].map { |name| Fledge::MobileProject::IOSFrameworkTools::Pack.new(name, ["d/#{name}.framework", "s/#{name}.framework"], "F/#{name}.xcframework") }

    recorded = recording_commands { Fledge::MobileProject::IOSFrameworkTools.new.create_xcframeworks(packs) }

    assert_equal [
      %w[xcodebuild -create-xcframework -framework d/a.framework -framework s/a.framework -output F/a.xcframework],
      %w[xcodebuild -create-xcframework -framework d/b.framework -framework s/b.framework -output F/b.xcframework],
    ], recorded.runs.sort
    assert_equal [Fledge::Xcode::INSTALL], recorded.hints.values.uniq
  end

  def test_a_computer_without_xcodes_tools_is_told_how_to_get_them
    path = ENV.fetch("PATH", nil)
    error = Dir.mktmpdir do |empty|
      ENV["PATH"] = empty
      assert_raises(Fledge::Error) { Fledge::MobileProject::IOSFrameworkTools.new.convert_plists(%w[a/Info.plist]) }
    ensure
      ENV["PATH"] = path
    end

    assert_includes error.message, "Install Xcode from the App Store or developer.apple.com, and run xcode-select --install."
  end

  def test_no_tool_starts_for_no_frameworks
    tools = Fledge::MobileProject::IOSFrameworkTools.new

    recorded = recording_commands do
      tools.install_names([])
      tools.convert_plists([])
      tools.create_xcframeworks([])
    end

    assert_equal [[], []], [recorded.runs, recorded.reads]
  end

  # An edit waits until a second has started, up to five seconds: run one
  # after another, the first would wait out its limit.
  def test_edits_run_several_at_a_time
    started = []
    waited = 0.0
    lock = Mutex.new
    together = Thread::ConditionVariable.new
    answer = proc do |*|
      lock.synchronize do
        began = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        started << began
        together.broadcast
        together.wait(lock, 5) while started.size < 2 && Process.clock_gettime(Process::CLOCK_MONOTONIC) - began < 5
        waited += Process.clock_gettime(Process::CLOCK_MONOTONIC) - began
      end
      ""
    end
    edits = 4.times.map { |index| EDIT.new("f#{index}", "x/f#{index}", "@rpath/f#{index}") }

    recording_commands(read: "install_name_tool", answer:) { Fledge::MobileProject::IOSFrameworkTools.new.install_names(edits) }

    assert_operator waited, :<, 5, "no two edits were running at once"
  end

  # No more than AT_ONCE at once, however many there are.
  def test_no_more_than_at_once_run_together
    running = 0
    peak = 0
    lock = Mutex.new
    answer = proc do |*|
      lock.synchronize { peak = [peak, running += 1].max }
      sleep 0.01
      lock.synchronize { running -= 1 }
      ""
    end
    edits = 40.times.map { |index| EDIT.new("f#{index}", "x/f#{index}", "@rpath/f#{index}") }

    recording_commands(read: "install_name_tool", answer:) { Fledge::MobileProject::IOSFrameworkTools.new.install_names(edits) }

    assert_operator peak, :<=, Fledge::MobileProject::IOSFrameworkTools::AT_ONCE
  end

  # The error names the framework it is about, the first of them in the
  # order of the edits, whichever finished first.
  def test_a_failed_edit_names_its_framework_and_the_first_of_them_is_the_error
    edits = %w[a b c].map { |name| EDIT.new(name, "x/#{name}", "@rpath/#{name}") }
    answer = proc do |*command|
      raise Fledge::Error, "install_name_tool failed (exit 1):\nno room in #{command.last}" if command.last == "x/b" || command.last == "x/c"

      ""
    end

    error = assert_raises(Fledge::Error) do
      recording_commands(read: "install_name_tool", answer:) { Fledge::MobileProject::IOSFrameworkTools.new.install_names(edits) }
    end

    assert_equal "b: install_name_tool failed (exit 1):\nno room in x/b", error.message
  end
end
