# frozen_string_literal: true

require_relative "test_helper"
require "fiddle"

# The folder only the developer can use that a Windows build makes its
# names in (Fledge::MobileExtensions::LockedFolder), with stand-ins for
# Windows' functions, which keep what each is given and answer as Windows
# does, so that each test runs on every system.
# test/mobile_spaceless_names_test.rb makes this computer's own.
class MobileLockedFolderTest < Minitest::Test
  Locked = Fledge::MobileExtensions::LockedFolder

  # Windows: the folders it made, each with the access list it was given,
  # and what it gives back for one.
  class StandInWindows
    attr_reader :made, :freed

    # +failing+ names the function that fails, and +reads+ is the access
    # list given back in place of the one a folder was made with.
    def initialize(failing: nil, reads: nil)
      @failing = failing
      @reads = reads
      @made = {} # : Hash[String, String]
      @held = {} # : Hash[Integer, Fiddle::Pointer]
      @freed = [] # : Array[Integer]
    end

    def bind(_library, name, _arguments, _result)
      -> (*values) { (name == @failing) ? 0 : __send__(name, *values) }
    end

    private def ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl, _revision, out, _size)
      hand(out, narrow(sddl))
    end

    private def CreateDirectoryW(path, attributes)
      size, address, inherit = attributes.unpack("L x4 J l x4")
      raise "not a SECURITY_ATTRIBUTES" unless size == attributes.bytesize && inherit == 0

      Dir.mkdir(narrow(path))
      @made[narrow(path)] = @held.fetch(address).to_s
      1
    end

    private def GetFileSecurityW(path, _part, descriptor, _size, _needed)
      sddl = @reads || @made.fetch(narrow(path))
      descriptor[0, sddl.bytesize + 1] = "#{sddl}\0"
      1
    end

    private def ConvertSecurityDescriptorToStringSecurityDescriptorW(descriptor, _revision, _part, out, length)
      wide = "#{descriptor[/\A[^\0]*/]}\0".encode(Encoding::UTF_16LE).b
      length[0, 4] = [wide.bytesize / 2].pack("L")
      hand(out, wide)
    end

    private def LocalFree(address)
      @freed << address
      0
    end

    # Writes where +text+ is into +out+, as Windows writes the address of
    # what it allocated.
    private def hand(out, text)
      held = Fiddle::Pointer.malloc(text.bytesize + 1, Fiddle::RUBY_FREE)
      held[0, text.bytesize + 1] = "#{text}\0".b
      @held[held.to_i] = held
      out[0, 8] = [held.to_i].pack("J")
      1
    end

    private def narrow(wide) = wide.dup.force_encoding(Encoding::UTF_16LE).encode(Encoding::UTF_8).delete("\0")
  end

  def setup
    @dir = Fledge::LongPath.of(Dir.mktmpdir)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_a_folder_is_made_with_rules_that_give_only_its_owner_and_windows_access
    windows = StandInWindows.new

    path = make(windows)

    assert_equal @dir, File.dirname(path)
    assert_match(/\Afledge-\h{16}\z/, File.basename(path))
    assert_equal({ path => "D:P(A;OICI;FA;;;OW)(A;OICI;FA;;;SY)" }, windows.made)
    assert_equal 2, windows.freed.size, "the descriptor and the string Windows allocated"
    refute_equal path, make(windows), "each folder has a name of its own"
  end

  def test_the_rules_windows_gives_back_may_have_flags_of_its_own
    path = make(StandInWindows.new(reads: "D:PAI(A;OICI;FA;;;OW)(A;OICI;FA;;;SY)"))

    assert_path_exists path
  end

  # A volume with no access rules takes a folder and keeps none, and a
  # list that is not protected, or has another rule, lets others in.
  def test_a_folder_without_exactly_those_rules_is_removed_and_refused
    [
      "D:NO_ACCESS_CONTROL",
      "D:(A;OICI;FA;;;OW)(A;OICI;FA;;;SY)",
      "D:P(A;OICI;FA;;;OW)(A;OICI;FA;;;SY)(A;CI;LC;;;BU)",
    ].each do |reads|
      error = assert_raises(Errno::EPERM) { make(StandInWindows.new(reads:)) }

      assert_includes error.message, "a folder in #{@dir} can't be kept from other users"
      assert_includes error.message, reads
      assert_empty Dir.children(@dir)
    end
  end

  def test_a_name_that_is_taken_is_refused_and_the_folder_there_left_alone
    error = assert_raises(Errno::EEXIST) { make(StandInWindows.new(failing: "CreateDirectoryW"), code: 183) }

    assert_includes error.message, "CreateDirectoryW: the name is taken"
  end

  def test_a_function_that_fails_raises_with_windows_error
    [
      "ConvertStringSecurityDescriptorToSecurityDescriptorW",
      "CreateDirectoryW",
      "GetFileSecurityW",
      "ConvertSecurityDescriptorToStringSecurityDescriptorW",
    ].each do |name|
      error = assert_raises(Errno::EACCES) { make(StandInWindows.new(failing: name), code: 5) }

      assert_includes error.message, "#{name} failed with Windows error 5"
    end
  end

  # Fiddle binds a function of a library by name: here one of the C
  # library's, which every system has.
  def test_a_function_is_bound_by_its_library_and_name
    library = "msvcrt" if Gem.win_platform?

    strlen = Locked.bind(library, "strlen", [Fiddle::TYPE_VOIDP], Fiddle::TYPE_INT)

    assert_equal 6, strlen.call("fledge")
  end

  private def make(windows, code: 0)
    security = Locked::WindowsSecurity.new(bind: windows.method(:bind), last_error: -> { code })
    Locked.make(@dir, windows: security)
  end
end
