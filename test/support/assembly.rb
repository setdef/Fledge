# frozen_string_literal: true

require "json"
require "open3"

# What the tests of Fledge::Assembly share: test/assembly_test.rb's, with
# fake runtimes alone, and test/integration/assembly_tools_test.rb's,
# with the tools of the platform the app is for.
module AssemblyHelpers
  LINUX = Fledge::Platform.find("x86_64-linux")
  MACOS = Fledge::Platform.find("arm64-darwin")
  WINDOWS = Fledge::Platform.find("x64-mingw-ucrt")

  # A windowed app with an icon, whose name has a space, and, unless
  # +installers+ says otherwise, no installers. With +opt_in+, its project
  # opts in to the opt-in runtimes.
  module WindowedApp
    def self.write(dir, installers: "", opt_in: false)
      root = FakeApp.write(dir, "window")
      File.write(File.join(root, "fledge.kdl"),
        "name \"Hello Window\"\nkind windowed\nidentifier \"com.example.HelloWindow\"\nicon art\n#{"installers #{installers}\n" if installers}" \
          "#{"accept-additional-license-obligations { opt-in-components }\n" if opt_in}")
      FakeRuntime.icons(root, "art")
      root
    end
  end

  def assemble(dir, app_root, platform: LINUX, runtime: FakeRuntime.write(dir, platform), app_files: {}, files: [])
    out = File.join(dir, "dist")
    Fledge::Assembly.new(app: Fledge::App.at(app_root), platform:, runtime:, out:, app_files:, files:).call
  end

  # What a build left in +dir+'s dist folder, but the cache directory
  # tag the folder keeps.
  def left_in(dir)
    Dir.children(File.join(dir, "dist")) - [Fledge::CacheTag::FILE]
  end

  # The archive at +archive+, unpacked by the system's tar into a folder
  # of +dir+, whose path it returns.
  def unpacked(dir, archive)
    place = File.join(dir, "unpacked")
    FileUtils.rm_rf(place)
    FileUtils.mkdir_p(place)
    out, status = Open3.capture2e(Fledge::Archive.tar, "-xf", archive, "-C", place)
    assert_predicate status, :success?, out
    place
  end

  # Every path below +folder+, relative to it.
  def tree(folder)
    Dir.glob("**/*", File::FNM_DOTMATCH, base: folder).reject { |path| File.basename(path) == "." }.sort
  end

  def unix!
    skip "a Unix app's symbolic links and modes are built on macOS or Linux" if Gem.win_platform?
  end

  # A Windows app is built on Windows, with the real Windows runtime's
  # launchers (FakeRuntime.windows).
  def windows!
    skip "a Windows app is built on Windows" unless Gem.win_platform?
    return if FakeRuntime.windows

    message = "no Windows runtime in FLEDGE_RUNTIME_DIR or tmp/runtime, whose launchers these tests run"
    ENV["FLEDGE_REQUIRE_RUNTIME"] ? flunk(message) : skip(message)
  end

  # The PE Subsystem of the Windows program at +path+: 2 for a GUI
  # program, 3 for a console one, as the runtime's llvm-readobj reads it.
  def subsystem(path)
    TestReaders.need(self, :pe)
    Fledge::Binary.read([path], readers: TestReaders.all).fetch(path).subsystem
  end

  # The version information Windows reads from the program at +path+, as
  # Explorer's Properties dialog shows it.
  def version_info(path)
    script = "(Get-Item -LiteralPath $env:PROGRAM).VersionInfo | Select-Object FileDescription, ProductName, CompanyName, " \
      "LegalCopyright, Comments, OriginalFilename, FileVersion, ProductVersion, FileMajorPart | ConvertTo-Json"
    JSON.parse(powershell(script, "PROGRAM" => path))
  end

  # Whether the icon Windows takes from the program at +path+ at each of
  # +sizes+, as Explorer and the taskbar do, is the one it loads from the
  # .ico file at +ico+ at that size, as "SIZE True" lines.
  def program_icons(path, ico, sizes)
    powershell(ICONS_SCRIPT, "PROGRAM" => path, "ICO" => ico, "SIZES" => sizes.join(" ")).split(/\r?\n/)
  end

  ICONS_SCRIPT = <<~POWERSHELL
    $ErrorActionPreference = 'Stop'
    Add-Type -AssemblyName System.Drawing
    Add-Type -Namespace Fledge -Name User -MemberDefinition @'
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern uint PrivateExtractIconsW(string file, int index, int width, int height, IntPtr[] icons, uint[] ids, uint count, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr LoadImageW(IntPtr instance, string name, uint type, int width, int height, uint flags);
    '@
    function Pixels($handle) {
      $stream = New-Object IO.MemoryStream
      [Drawing.Icon]::FromHandle($handle).ToBitmap().Save($stream, [Drawing.Imaging.ImageFormat]::Png)
      [Convert]::ToBase64String($stream.ToArray())
    }
    foreach ($size in [int[]]($env:SIZES -split ' ')) {
      $found = New-Object IntPtr[] 1
      [void][Fledge.User]::PrivateExtractIconsW($env:PROGRAM, 0, $size, $size, $found, (New-Object uint32[] 1), 1, 0)
      $file = [Fledge.User]::LoadImageW([IntPtr]::Zero, $env:ICO, 1, $size, $size, 0x10)
      "$size $((Pixels $found[0]) -ceq (Pixels $file))"
    }
  POWERSHELL

  private def powershell(script, env)
    script = "[Console]::OutputEncoding = [Text.Encoding]::UTF8\n#{script}"
    out, status = Open3.capture2e(env, "powershell", "-NoProfile", "-NonInteractive", "-Command", script)
    assert_predicate status, :success?, out
    out.force_encoding(Encoding::UTF_8)
  end

  def mac!
    skip "a Mac app is built on a Mac" unless RUBY_PLATFORM.include?("darwin")
  end

  # An AppImage is built on Linux, with mksquashfs (as app_image_test.rb
  # checks).
  def appimage!
    skip "an AppImage is built on Linux, with mksquashfs" unless RUBY_PLATFORM.include?("linux") && system("mksquashfs", "-version", out: File::NULL)
  end

  # A project of several programs: a windowed one, with an
  # icon, and two console ones, sharing one project.
  module Programs
    def self.write(dir, installers: "")
      root = FakeApp.write(dir, "game")
      FileUtils.mkdir_p(File.join(root, "bin"))
      %w[gui.rb bin/cli bin/tui].each { |path| File.write(File.join(root, path), "") }
      File.write(File.join(root, "fledge.kdl"), <<~KDL)
        name Game
        version "1.2.3"
        installers #{installers}
        program "gui.rb" name="Play Game" kind=windowed identifier="com.example.Game" icon=art
        program "bin/cli" name="game-cli"
        program "bin/tui" identifier="com.example.GameTui"
      KDL
      FakeRuntime.icons(root, "art")
      root
    end
  end
end
