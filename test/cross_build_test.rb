# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/deb_reading"
require_relative "support/fledge_folder"
require_relative "support/gem_app_build"
require_relative "support/git_repos"
require_relative "support/hidden_program"
require_relative "support/rpm_reading"
require_relative "support/stand_in_makensis"
require_relative "support/stand_in_seal"
require_relative "support/stand_in_signer"
require "zip"

# fledge build --target, through real streams: an app for another platform
# than the computer's, from real gems served over HTTP into fake runtimes.
class CrossBuildTest < Minitest::Test
  include DebReading
  include RpmReading
  include GemAppBuild

  WINDOWS = "x64-mingw-ucrt"

  def pure_project(**)
    foo = FakeGem.build(@gems, "foo", "1.0.0", executables: ["foo"], files: { "lib/foo.rb" => "# foo\n", "exe/foo" => "puts 'foo'\n" })
    project(dependencies: { "foo" => ">= 0" }, locked: [foo], **)
  end

  def cross(root, target = WINDOWS, *argv, **)
    build("--target", target, *argv, File.join(root, "exe/my_app"), **)
  end

  # Leaves no runtime to download or to take from the folder, so that a
  # refusal that waited for one would be another message.
  def remove_runtimes
    FileUtils.rm(Dir[File.join(@runtimes, "*")])
  end

  def test_an_app_of_ruby_alone_is_built_for_windows_on_another_computer
    root = pure_project

    %w[x64-mingw-ucrt aarch64-mingw-ucrt].product(%w[x86_64-linux arm64-darwin-25]).each do |target, computer|
      out, err, status = cross(root, target, host: computer)

      assert_equal [0, "#{absolute("dist/MyApp-#{target}.zip")}\n"], [status, out], "#{computer}: #{err}"
      folder = File.join(@dir, "dist/MyApp-#{target}")
      assert_path_exists File.join(folder, "MyApp.exe")
      assert_path_exists File.join(folder, "ruby/lib/ruby/gems/4.1.0+5/gems/foo-1.0.0/lib/foo.rb")
      assert_includes File.read(File.join(folder, "fledge.cfg")), "for #{target}:"
    end
  end

  def test_an_app_is_built_for_the_other_processors_windows_on_windows
    root = pure_project

    { "aarch64-mingw-ucrt" => WINDOWS, WINDOWS => "aarch64-mingw-ucrt" }.each do |target, computer|
      out, err, status = cross(root, target, host: computer)

      assert_equal [0, "#{absolute("dist/MyApp-#{target}.zip")}\n"], [status, out], "#{computer}: #{err}"
    end
  end

  # Windows' signing tool signs an app for either processor, and a command
  # signs one on any computer, so only what no such computer can do is
  # refused.
  def test_signing_a_windows_app_is_not_refused_where_it_can_be_done
    root = pure_project
    remove_runtimes
    command = [[%w[--sign-command sign.cmd], {}], [[], { "FLEDGE_SIGN_COMMAND" => "sign.cmd %1" }]]
    [[WINDOWS, "aarch64-mingw-ucrt", [[%w[--sign me], {}], *command]], ["arm64-darwin-25", WINDOWS, command]].each do |computer, target, asked|
      asked.each do |argv, env|
        File.write(File.join(root, "fledge.kdl"), "build-tools #true\n")

        _, err, status = cross(root, target, *argv, host: computer, env:)

        assert_equal 1, status, argv.inspect
        assert_equal 1, err.lines.size, err
        assert_includes err, "build-tools"
      end
    end
  end

  # The command a developer wrote for this computer's shell signs the
  # program of a Windows app built here.
  def test_a_windows_app_built_on_another_computer_is_signed_by_the_developers_command
    root = pure_project

    StandInSigner.with do |signer, signed|
      _, err, status = cross(root, WINDOWS, env: { "FLEDGE_SIGN_COMMAND" => "\"#{signer}\" %1" })

      assert_equal 0, status, err
      program = absolute("dist/MyApp-#{WINDOWS}/MyApp.exe")
      assert_includes signed.call, Fledge::Nsis.host_path(program)
      assert File.binread(program).end_with?(StandInSigner::MARKER)
    end
  end

  WINDOWED = "kind \"windowed\"\nidentifier \"com.example.MyApp\"\n"

  def windowed_project(kdl = "")
    pure_project.tap { |root| File.write(File.join(root, "fledge.kdl"), "#{WINDOWED}#{kdl}") }
  end

  # Gives the runtimes' folder a Windows runtime with NSIS in it, and the
  # makensis of each of +computers+.
  def give_nsis(*computers)
    %w[x64-mingw-ucrt aarch64-mingw-ucrt].each { |name| FakeRuntime.write(@runtimes, Fledge::Platform.find(name), extra: StandInMakensis.nsis) }
    computers.each { |name| StandInMakensis.write(@runtimes, Fledge::Platform.find(name)) }
  end

  UNCHECKED = { "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1" }.freeze

  # Every computer that isn't Windows' takes the makensis that Fledge
  # publishes for it, and glibc's Linux the one that musl's takes.
  def test_a_windows_app_gets_its_setup_program_on_every_other_system
    root = windowed_project
    give_nsis("arm64-darwin", "x86_64-linux", "aarch64-linux")

    %w[arm64-darwin-25 x86_64-linux x86_64-linux-musl aarch64-linux aarch64-linux-musl].product(%w[x64-mingw-ucrt aarch64-mingw-ucrt]).each do |computer, target|
      out, err, status = cross(root, target, host: computer, env: UNCHECKED)

      base = absolute("dist/MyApp-#{target}")
      assert_equal [0, "#{base}.zip\n#{base}-setup.exe\n"], [status, out], "#{computer}: #{err}"
      setup = File.read("#{base}-setup.exe", encoding: "UTF-8")
      assert_match(/\AMZ makensis(\.rb)?\nNSISDIR=\S*nsis\nLC_ALL=\nLC_CTYPE=C\.UTF-8\n/, setup)
      assert_includes setup, "Name \"MyApp\"\n"
      assert_path_exists "#{base}-setup.exe.sha256"
      refute(Dir.glob("**/*", base:).any? { |path| path.include?("makensis") })
    end
  end

  # The runtime's own makensis runs on Windows on either processor.
  def test_a_windows_computer_writes_the_setup_program_for_the_other_processor_with_the_runtimes_nsis
    root = windowed_project
    give_nsis

    out, err, status = cross(root, "aarch64-mingw-ucrt", host: WINDOWS, env: UNCHECKED)

    assert_equal 0, status, err
    assert_equal %w[MyApp-aarch64-mingw-ucrt.zip MyApp-aarch64-mingw-ucrt-setup.exe], out.lines(chomp: true).map { |path| File.basename(path) }
  end

  def test_an_unsigned_setup_program_is_said_to_be_with_what_windows_shows
    root = windowed_project
    give_nsis("x86_64-linux")

    _, err, status = cross(root, env: UNCHECKED)

    assert_equal 0, status, err
    assert_equal "fledge build: The setup program isn't signed. On a computer that downloads it, Windows says that it protected the PC, " \
      "and runs the setup program only after its person chooses More info, then Run anyway.\n", err.lines.last
    build = Fledge::CrossBuild.new(computer: Fledge::Platform.find(WINDOWS), target: Fledge::Platform.find("aarch64-mingw-ucrt"))
    assert_nil build.signature(Fledge::App.at(File.join(root, "exe/my_app")), signed: true)
  end

  # An app whose files don't fit in a setup program gets everything else,
  # on each system that writes one, and nothing of an earlier build's.
  def test_an_app_too_large_for_a_setup_program_gets_its_other_files
    root = msix_project("", installers: "nsis msix")
    give_nsis("arm64-darwin", "x86_64-linux")
    base = absolute("dist/MyApp-#{WINDOWS}")
    FileUtils.mkdir_p(File.dirname(base))

    ["arm64-darwin-25", "x86_64-linux", WINDOWS].each do |host|
      File.write("#{base}-setup.exe", "an earlier build's")

      out, err, status = cross(root, host:, env: UNCHECKED, capacity: Fledge::Nsis::Capacity.new(most: 1))

      assert_equal [1, "#{base}.zip\n#{base}.msix\n"], [status, out], "#{host}: #{err}"
      assert_equal %w[.msix .msix.sha256 .zip .zip.sha256], Dir.glob("#{base}.*").map { |path| path.delete_prefix(base) }.sort
      assert_path_exists "#{base}/MyApp.exe"
      refute_path_exists "#{base}-setup.exe"
      refute_includes err, "The setup program isn't signed"
      assert_match(/\Afledge build: fledge didn't write MyApp-#{WINDOWS}-setup\.exe, since the app is too large for a Windows setup program\. One can hold 1 bytes, and \S+ alone has [\d,]+\.\n\z/, err.lines[-2])
      assert_equal "fledge build: Ship MyApp-#{WINDOWS}.zip, or make the app smaller (#{Fledge::Installers::SMALLER}). " \
        "To build without a setup program, write installers in fledge.kdl without nsis.\n", err.lines.last
    end
  end

  # makensis isn't run for an app that doesn't fit, and its failure for any
  # other reason still leaves nothing.
  def test_any_other_failure_of_makensis_still_leaves_nothing
    root = windowed_project
    nsis = Fledge::Entry.file("tools/nsis/Bin/makensis.exe", "")
    FakeRuntime.write(@runtimes, Fledge::Platform.find(WINDOWS), extra: [nsis])
    StandInMakensis.write(@runtimes, Fledge::Platform.find("x86_64-linux"), "abort 'Internal compiler error #12345'\n")

    out, err, status = cross(root, env: UNCHECKED)

    assert_equal [1, ""], [status, out]
    assert_equal "fledge build: makensis could not write MyApp-#{WINDOWS}-setup.exe:\nfledge build: Internal compiler error #12345\n", err.lines.last(2).join
    assert_equal ["CACHEDIR.TAG"], Dir.children(absolute("dist"))
  end

  # A windowed project that lists an MSIX package, with the icons the
  # package and the program take, whose msix node ends with +msix+.
  def msix_project(msix = "", installers: "msix")
    root = windowed_project("icon \"icons/icon\"\npublisher \"Example\"\ninstallers #{installers}\nwindows {\n    msix publisher=\"CN=Example\" #{msix}\n}\n")
    FileUtils.cp_r(File.expand_path("fixtures/windowed_app/icons", __dir__), root)
    root
  end

  # The publisher in the manifest of the MSIX package at +path+.
  def publisher(path)
    Zip::File.open(path) { |zip| zip.get_entry("AppxManifest.xml").get_input_stream.read[/Publisher="([^"]*)"/, 1] }
  end

  # Fledge writes an MSIX package itself, so a computer of another platform
  # does too, with the same bytes wherever it is, dated by
  # SOURCE_DATE_EPOCH.
  def test_an_msix_package_is_written_for_a_windows_app_on_every_other_system_with_the_same_bytes
    root = msix_project
    path = "dist/MyApp-#{WINDOWS}.msix"

    built = %w[x86_64-linux arm64-darwin-25].map do |computer|
      out, err, status = cross(root, host: computer)

      assert_equal [0, "#{absolute(path)}\n"], [status, out.lines.last], "#{computer}: #{err}"
      assert_path_exists File.join(@dir, "#{path}.sha256")
      File.binread(File.join(@dir, path))
    end

    assert_equal(*built)
    cross(root, env: { "SOURCE_DATE_EPOCH" => "1700000000" })
    assert_equal [2023], Zip::File.open(File.join(@dir, path)) { |zip| zip.entries.map { |entry| entry.time.year }.uniq }
  end

  def test_an_unsigned_msix_package_is_said_to_be_with_how_windows_takes_it
    {
      "" => ". A person can't install it by opening it: an administrator installs it with PowerShell's Add-AppxPackage -AllowUnsigned.",
      "allow-unsigned=#false" => ", and Windows installs it only once you or the Microsoft Store signs it.",
    }.each do |msix, says|
      _, err, status = cross(msix_project(msix), host: "arm64-darwin-25")

      assert_equal 0, status, err
      assert_equal "fledge build: The MSIX package isn't signed#{says}\n", err.lines.last
    end
  end

  def test_a_developers_command_signs_an_msix_package_built_on_another_computer
    root = msix_project

    StandInSigner.with do |signer, signed|
      _, err, status = cross(root, env: { "FLEDGE_SIGN_COMMAND" => "\"#{signer}\" %1" })

      assert_equal 0, status, err
      package = absolute("dist/MyApp-#{WINDOWS}.msix")
      assert_equal Fledge::Nsis.host_path(package), signed.call.last
      assert File.binread(package).end_with?(StandInSigner::MARKER)
      refute_includes err, "isn't signed"
    end
    assert_equal "CN=Example", publisher(File.join(@dir, "dist/MyApp-#{WINDOWS}.msix"))
  end

  def test_a_build_that_has_no_makensis_says_what_is_missing_and_writes_nothing
    root = windowed_project

    _, err, status = cross(root)

    assert_equal 1, status
    name = "fledge-makensis-#{Fledge::VERSION}-x86_64-linux-musl.tar.gz"
    assert_includes err, "FLEDGE_RUNTIME_DIR is #{@runtimes}, which has no #{name}: copy it there from Fledge's v#{Fledge::VERSION} release"
    assert_includes err, "write installers in fledge.kdl without nsis"
    assert_empty Dir.glob("dist/*", base: @dir).grep_v("dist/CACHEDIR.TAG")
  end

  # Only a build that writes a setup program needs makensis.
  def test_a_windows_app_that_gets_no_setup_program_needs_no_makensis
    ["installers dmg\n", "installers\n"].each do |kdl|
      _, err, status = cross(windowed_project(kdl))

      assert_equal 0, status, err
      refute_includes err, "makensis"
      refute_includes err, "setup program"
    end
  end

  # A project that lists an installer this computer can't write gets no
  # app without it.
  def test_a_listed_installer_that_cant_be_made_here_stops_the_build_before_it_starts
    root = windowed_project("installers dmg\n")

    out, err, status = cross(root, "arm64-darwin")

    assert_equal [1, ""], [status, out]
    assert_equal "fledge build: fledge.kdl's installers has dmg, which fledge build writes for arm64-darwin only on an arm64-darwin computer. " \
      "Build there, or take dmg out of installers.\n", err
    assert_empty Dir.glob("dist/*", base: @dir).grep_v("dist/CACHEDIR.TAG")
  end

  # The list serves every platform, so an installer for another system
  # than the target's stops nothing.
  def test_a_listed_installer_of_another_system_stops_no_build
    root = windowed_project("installers dmg nsis\n")
    give_nsis("x86_64-linux")

    _, err, status = cross(root, env: UNCHECKED)

    assert_equal 0, status, err
  end

  def test_an_app_that_would_have_no_installer_says_nothing_of_one
    root = pure_project
    File.write(File.join(root, "fledge.kdl"), "kind \"console\"\n")

    _, err, status = cross(root)

    assert_equal 0, status, err
    refute_includes err, "installer"
  end

  def test_the_packages_fledge_kdl_asks_for_are_written
    root = pure_project
    File.write(File.join(root, "fledge.kdl"), "kind \"console\"\npackages { rubygems \"my-app\" }\n")

    out, err, status = cross(root)

    assert_equal 0, status, err
    assert_equal %w[.zip .gem .gem], out.lines.map { |line| File.extname(line.chomp) }
  end

  def test_a_target_that_is_this_computers_platform_is_a_plain_build
    root = pure_project
    File.write(File.join(root, "fledge.kdl"), "kind \"console\"\n")

    out, err, status = cross(root, "x86_64-linux")

    assert_equal [0, "#{absolute('dist/MyApp-x86_64-linux.tar.gz')}\n"], [status, out], err
  end

  # A Windows disk keeps no executable bit and no link, so the archive
  # takes the runtime's from the runtime, and the project's from git.
  def test_an_archive_for_linux_made_on_windows_keeps_executable_files_and_links
    root = pure_project
    File.write(File.join(root, "fledge.kdl"), "kind \"console\"\n")
    File.write(File.join(root, "start.sh"), "#!/bin/sh\n")
    File.write(File.join(root, "latest"), "start.sh")
    FakeRepo.git(root, "init", "--quiet")
    FakeRepo.git(root, "add", ".")
    FakeRepo.git(root, "update-index", "--chmod=+x", "start.sh")
    blob = FakeRepo.git(root, "hash-object", "-w", "latest").strip
    FakeRepo.git(root, "update-index", "--cacheinfo", "120000,#{blob},latest")
    linux = Fledge::Platform.find("x86_64-linux")
    FakeRuntime.write(@runtimes, linux, extra: [Fledge::Entry.symlink("lib/libruby.so", "ruby")])

    out, err, status = cross(root, "x86_64-linux", host: WINDOWS)

    assert_equal [0, "#{absolute('dist/MyApp-x86_64-linux.tar.gz')}\n"], [status, out], err
    members = Fledge::Archive::Headers.read(out.chomp).to_h { |entry| [entry.path.delete_prefix("MyApp-x86_64-linux/"), entry] }
    assert_equal 0o755, members.fetch("app/start.sh").mode
    assert_equal 0o644, members.fetch("app/fledge.kdl").mode
    assert_equal 0o755, members.fetch("MyApp").mode
    assert_equal [:symlink, "start.sh"], [members.fetch("app/latest").type, members.fetch("app/latest").link]
    assert_equal [:symlink, "ruby"], [members.fetch("lib/libruby.so").type, members.fetch("lib/libruby.so").link]
    refute File.symlink?(File.join(@dir, "dist/MyApp-x86_64-linux/lib/libruby.so"))
    refute_path_exists File.join(@dir, "dist/MyApp-x86_64-linux/app/latest")
  end

  def test_a_console_app_is_built_for_a_mac_on_windows
    root = pure_project
    File.write(File.join(root, "fledge.kdl"), "kind \"console\"\n")

    out, err, status = cross(root, "arm64-darwin", host: WINDOWS)

    assert_equal [0, "#{absolute('dist/MyApp-arm64-darwin.tar.gz')}\n"], [status, out], err
  end

  # A package is written from the app's folder, which on Windows has lost
  # what an app for macOS or Linux needs.
  def test_packages_for_linux_are_refused_on_windows_before_anything_is_downloaded
    root = pure_project
    File.write(File.join(root, "fledge.kdl"), "kind \"console\"\npackages { rubygems \"my-app\" }\n")
    remove_runtimes

    _, err, status = cross(root, "x86_64-linux", host: WINDOWS)

    assert_equal 1, status
    assert_equal "fledge build: fledge.kdl's packages are written from the app's folder, which keeps no symbolic link or " \
      "executable file on Windows, so this computer can't write them for x86_64-linux. Take packages out, or build on macOS " \
      "or Linux.\n", err
    assert_empty @server.requests
  end

  def test_a_console_app_of_ruby_alone_is_built_for_a_mac_on_linux
    root = pure_project
    File.write(File.join(root, "fledge.kdl"), "kind \"console\"\n")

    out, err, status = cross(root, "arm64-darwin")

    assert_equal [0, "#{absolute('dist/MyApp-arm64-darwin.tar.gz')}\n"], [status, out], err
    assert_path_exists File.join(@dir, "dist/MyApp-arm64-darwin/MyApp")
    assert_includes File.read(File.join(@dir, "dist/MyApp-arm64-darwin/fledge.cfg")), "for arm64-darwin:"
    refute_includes err, "installer"
  end

  # A build that can't sign as a Mac would says what it did, and what that
  # means for the person who gets the app.
  def test_a_mac_app_built_elsewhere_says_how_it_is_signed_and_what_its_person_sees
    root = pure_project
    File.write(File.join(root, "fledge.kdl"), "kind \"console\"\n")

    _, err, status = cross(root, "arm64-darwin")

    assert_equal 0, status, err
    assert_equal "fledge build: Signed the app ad hoc: only a Mac signs it with your identity and has Apple notarize it. " \
      "A Mac that downloads it in a web browser ends the program before it prints anything, until its person runs " \
      "xattr -dr com.apple.quarantine on the app's folder.\n", err.lines.grep(/ad hoc/).join
    _, err, = cross(root, "x86_64-linux", host: WINDOWS)
    refute_includes err, "ad hoc"
  end

  def test_a_mac_app_built_on_another_computer_has_the_projects_keys_in_its_info_plist
    root = windowed_project("installers\nmacos { info-plist \"Info.plist\" }\n")
    File.write(File.join(root, "Info.plist"), Fledge::PropertyList.dump({ "LSUIElement" => true }))

    ["x86_64-linux", WINDOWS].each do |computer|
      _, err, status = StandInSeal.with { cross(root, "arm64-darwin", host: computer) }

      assert_equal 0, status, err
      plist = File.join(@dir, "dist/MyApp-arm64-darwin/MyApp.app/Contents/Info.plist")
      assert Fledge::PropertyList.read(File.binread(plist)).fetch("LSUIElement"), computer
    end
  end

  def test_a_windowed_mac_app_says_what_macos_says_of_it
    target = Fledge::CrossBuild.new(computer: Fledge::Platform.find("x86_64-linux"), target: Fledge::Platform.find("arm64-darwin"))
    root = pure_project
    File.write(File.join(root, "fledge.kdl"), "kind \"windowed\"\nidentifier \"com.example.MyApp\"\n")

    said = target.signature(Fledge::App.at(File.join(root, "exe/my_app")), signed: false)

    assert_includes said, "Open Anyway in System Settings, under Privacy & Security"
  end

  # A stand-in for the pinned rcodesign in the folder of runtimes, which
  # the build takes as it takes a runtime: what it is asked to do is
  # RcodesignTest's.
  def test_a_windowed_mac_app_needs_rcodesign_on_another_computer
    root = pure_project
    File.write(File.join(root, "fledge.kdl"), "kind \"windowed\"\nidentifier \"com.example.MyApp\"\n")

    %w[x86_64-linux x64-mingw-ucrt].each do |computer|
      _, err, status = cross(root, "arm64-darwin", host: computer)

      assert_equal 1, status, computer
      assert_match(/FLEDGE_RUNTIME_DIR is .*, which has no apple-codesign-.*: copy it there from https:/, err, computer)
      assert_empty Dir.glob("dist/*", base: @dir).grep_v("dist/CACHEDIR.TAG"), computer
    end
  end

  def test_what_only_a_mac_can_do_is_refused_for_a_mac_app_built_on_linux
    root = pure_project
    remove_runtimes
    unsigned = "--sign signs a Mac app with Apple's codesign, which fledge build runs only on a Mac. Build without it, or build on a Mac."
    {
      [%w[--sign me], {}, ""] => unsigned,
      [%w[--sign -], {}, ""] => unsigned,
      [%w[--sign-command sign.cmd], {}, ""] => "--sign-command signs a Windows app with a command, and a Mac app is signed with --sign, " \
        "on a Mac. Build without it, or build on a Mac.",
      [[], { "FLEDGE_SIGN_COMMAND" => "sign.cmd %1" }, ""] => "FLEDGE_SIGN_COMMAND is set, and it signs only Windows apps, so the " \
        "Mac app would go unsigned. Unset it to build an unsigned app, or build on a Mac.",
      [%w[--sign me --notarize me], {}, ""] => "--notarize has Apple notarize a macOS app; build it on a Mac, or build this one without --notarize",
      [[], {}, "accept-additional-license-obligations { libraries \"libSDL3.0.dylib\" }\n"] => "fledge.kdl's " \
        "accept-additional-license-obligations { libraries } copies macOS libraries from the computer that builds, and only a Mac " \
        "has them. Take libraries out, or build on a Mac.",
    }.each do |(argv, env, kdl), message|
      File.write(File.join(root, "fledge.kdl"), "kind \"console\"\n#{kdl}")

      _, err, status = cross(root, "arm64-darwin", *argv, env:)

      assert_equal 1, status, argv.inspect
      assert_includes err.lines, "fledge build: #{message}\n", argv.inspect
    end
    assert_empty @server.requests
  end

  # A gem's build for a Mac ships from any computer, its compiled files
  # judged and changed as on a Mac.
  def test_a_gems_build_for_a_mac_ships_from_another_computer_with_its_run_paths_cleaned
    compiled = Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], rpaths: %w[@loader_path/a /opt/b])
    built = FakeGem.build(@gems, "built", "1.0.0", platform: "arm64-darwin", files: { "lib/built.bundle" => compiled })
    root = project(dependencies: { "built" => ">= 0" }, locked: [built])
    File.write(File.join(root, "fledge.kdl"), "kind \"console\"\n")

    %w[x86_64-linux x64-mingw-ucrt].each do |computer|
      out, err, status = cross(root, "arm64-darwin", host: computer)

      assert_equal [0, "#{absolute('dist/MyApp-arm64-darwin.tar.gz')}\n"], [status, out], "#{computer}: #{err}"
      shipped, = Dir.glob("dist/MyApp-arm64-darwin/**/built-1.0.0-arm64-darwin/lib/built.bundle", base: @dir)
      assert_equal ["@loader_path/a"], Fledge::Binary.read([File.join(@dir, shipped)]).values.first.rpaths
    end
  end

  def test_a_gem_with_an_extension_is_named_for_a_mac_on_linux
    source = FakeGem.build(@gems, "built", "1.0.0", extensions: ["ext/extconf.rb"], files: { "ext/extconf.rb" => "raise 'compiled'\n" })
    root = project(dependencies: { "built" => ">= 0" }, locked: [source])
    File.write(File.join(root, "fledge.kdl"), "kind \"console\"\n")

    _, err, status = cross(root, "arm64-darwin")

    assert_equal 1, status
    assert_includes err, "  built 1.0.0 has an extension, which only a Mac compiles, since Apple's SDK may run only on a Mac, and vendor/fledge/arm64-darwin/built-1.0.0.tar.gz isn't there.\n"
    assert_includes err, "Run fledge vendor on a Mac, and bring its vendor/fledge folder here, with a commit or a copy, then build again. Or lock a " \
      "build of each for arm64-darwin if it publishes one (fledge bundle lock --add-platform arm64-darwin), or build the app on a Mac.\n"
  end

  # Everything that can be refused without a download is refused at once,
  # so that a developer fixes it in one go.
  def test_every_refusal_that_needs_no_download_comes_at_once
    root = pure_project(platforms: ["x86_64-linux"])
    File.write(File.join(root, "fledge.kdl"), "build-tools #true\naccept-additional-license-obligations { visual-c-runtime }\n")
    remove_runtimes

    out, err, status = cross(root, WINDOWS, "--sign", "0123456789abcdef0123456789abcdef01234567")

    assert_equal [1, ""], [status, out]
    assert_equal [
      "--sign signs a Windows app with signtool, which fledge build runs only on Windows. Sign it with a command of your own, as " \
        "--sign-command \"COMMAND %1\", build without it, or build on a Windows computer.",
      "fledge.kdl's build-tools puts Fledge and its compiled gems, as this computer has them, in the app, which #{WINDOWS} can't run. " \
        "Take build-tools out, or build on an #{WINDOWS} computer.",
      "fledge.kdl's accept-additional-license-obligations { visual-c-runtime } copies Microsoft's DLLs from the computer that builds, and " \
        "this one has none for #{WINDOWS}. Write windows { visual-c-runtime central } in their place, or build on an #{WINDOWS} computer.",
      "#{root}/Gemfile.lock locks no gems for #{WINDOWS}. Run fledge bundle lock --add-platform #{WINDOWS}, then build again.",
    ].map { |line| "fledge build: #{line}\n" }.join, err
    assert_empty @server.requests
    refute_path_exists File.join(@dir, "dist")
  end

  def test_every_gem_with_no_build_for_the_target_is_named_before_anything_is_downloaded
    linux = %w[one two].map { |name| FakeGem.build(@gems, name, "1.0.0", platform: "x86_64-linux") }
    root = project(dependencies: { "one" => ">= 0", "two" => ">= 0" }, locked: linux)
    remove_runtimes

    _, err, status = cross(root)

    assert_equal 1, status
    assert_equal 2, err.lines.grep(/locks no build of (one|two) for #{WINDOWS}/).size, err
    assert_empty @server.requests
  end

  def test_notarize_is_refused_for_another_platform
    _, err, status = cross(pure_project, WINDOWS, "--sign", "me", "--notarize", "me")

    assert_equal 1, status
    assert_includes err.lines, "fledge build: --notarize has Apple notarize a macOS app; build it on a Mac, or build this one without --notarize\n"
  end

  # A project whose lockfile locks each of +gems+ for +target+ as source with
  # an extension: its name, with FakeGem.build's options.
  def compiled_project(gems)
    sources = gems.map do |name, options|
      FakeGem.build(@gems, name, "1.0.0", extensions: ["ext/extconf.rb"], files: { "ext/extconf.rb" => "raise 'compiled'\n" }, **options)
    end
    project(dependencies: gems.keys.to_h { |name| [name, ">= 0"] }, locked: sources)
  end

  # llvm-mingw comes first, whose tools unpack the system's files.
  def test_a_gem_for_linux_compiles_on_another_computer
    root = compiled_project("one" => {})
    msys2 = File.join(@dir, "msys64")
    Fledge::Entry.file("usr/bin/msys-2.0.dll", "").write_into(msys2)

    { "arm64-darwin-25" => "x86_64-linux", "aarch64-linux" => "x86_64-linux", "x86_64-linux" => "x86_64-linux-musl", "x64-mingw-ucrt" => "x86_64-linux" }.each do |host, target|
      _, err, status = cross(root, target, host:, env: { "MSYS2_PATH" => msys2 })

      assert_equal 1, status
      assert_match(/has no llvm-mingw-\S+: copy it there from https:\S+\. It is llvm-mingw \d+ \(\d+\.\d MB\), which compiles gems for Windows and Linux/, err)
    end
  end

  # What can't be compiled here is known from the gem alone, and from the
  # Rust that is installed, so every such gem is named before any gem
  # compiles, or llvm-mingw is looked for.
  def test_the_gems_that_do_not_compile_for_windows_from_another_computer_are_named_at_once
    library = { extensions: ["ext/Rakefile"], files: { "ext/Rakefile" => "" }, dependencies: { "ffi-compiler" => ">= 0" } }
    root = compiled_project("fine" => {}, "ferrous" => { extensions: ["ext/Cargo.toml"], files: { "ext/Cargo.toml" => "[package]\n" } },
      "ffi-compiler" => { extensions: [], files: { "lib/ffi-compiler.rb" => "" } }, "library" => library)

    out, err, status = HiddenProgram.hide("rustc") { cross(root) }

    assert_equal [1, ""], [status, out]
    assert_includes err, "fledge build: #{WINDOWS} apps with these gems can't be built on this computer:\n"
    assert_includes err, "  ferrous 1.0.0 is a Rust extension, and compiling it needs Rust and Cargo, which fledge could not run here. Install " \
      "Rust, and add the target with rustup target add x86_64-pc-windows-gnullvm.\n"
    assert_includes err, "  library 1.0.0 has a library that ffi-compiler builds"
    assert_includes err, "or build the app on an #{WINDOWS} computer.\n"
    refute_includes err, "fine 1.0.0"
    refute_includes err, "llvm-mingw"
  end

  def test_a_computer_that_llvm_mingw_has_no_build_for_is_told_so
    root = compiled_project("one" => {})

    _, err, status = cross(root, WINDOWS, host: "x86_64-linux-musl")

    assert_equal 1, status
    assert_includes err, "  one 1.0.0 has an extension to compile. llvm-mingw, which compiles gems for other platforms, has no build that runs on Linux with musl.\n"
  end

  # A gem would link that folder's libraries, or the ones that the program
  # tells it of, which are this computer's.
  def test_a_build_option_that_leads_to_a_folder_or_a_program_of_this_computer_is_refused
    root = compiled_project("one" => {})
    program = File.join(@dir, "xml2-config")
    File.write(program, "")
    FileUtils.mkdir_p(File.join(root, ".bundle"))
    ["--with-xml2-dir=#{@dir}", "--with-xml2-config=#{program}"].each do |option|
      File.write(File.join(root, ".bundle/config"), "---\nBUNDLE_BUILD__ONE: \"#{option}\"\n")

      _, err, status = cross(root)

      assert_equal 1, status
      assert_includes err, "  one 1.0.0 has the build option #{option}, which leads to this computer's #{option[/=(.*)/, 1]}, and this computer's libraries " \
        "can't load on #{WINDOWS}. Take the option out of Bundler's settings to compile the gem without it (fledge bundle config unset build.one).\n"
    end
  end

  # llvm-mingw is one download for each computer, which a person who
  # compiles without the internet puts beside the runtimes.
  def test_a_folder_of_runtimes_that_lacks_llvm_mingw_says_what_to_copy_there
    root = compiled_project("one" => {})

    _, err, status = cross(root, host: "arm64-darwin-25")

    assert_equal 1, status
    assert_match(/has no llvm-mingw-\d+-ucrt-macos-universal\.tar\.xz: copy it there from https:\S+\. It is llvm-mingw \d+ \(\d+\.\d MB\)/, err)
  end

  # A build a gem publishes for the target ships as it does there, judged
  # by the same code.
  def test_a_gems_build_for_the_target_ships_from_another_computer
    {
"x86_64-linux" => ["arm64-darwin-25", Binaries.elf(needed: %w[libc.so.6]), "tar.gz"],
WINDOWS => ["x86_64-linux", Binaries.pe(needed: %w[KERNEL32.dll]), "zip"],
}.each do |target, (computer, compiled, extension)|
      built = FakeGem.build(@gems, "built", "1.0.0", platform: target, files: { "lib/built.so" => compiled })
      root = project(dependencies: { "built" => ">= 0" }, locked: [built])

      out, err, status = cross(root, target, host: computer)

      assert_equal [0, "#{absolute("dist/MyApp-#{target}.#{extension}")}\n"], [status, out], err
      assert_equal 1, Dir.glob("dist/MyApp-#{target}/**/gems/built-1.0.0*/lib/built.so", base: @dir).size
    end
  end

  def test_a_gems_build_for_the_target_is_refused_from_another_computer_as_it_is_there
    built = FakeGem.build(@gems, "built", "1.0.0", platform: "x86_64-linux",
      files: { "lib/built.so" => Binaries.elf(needed: %w[libc.so.6 libxml2.so.2]) })
    root = project(dependencies: { "built" => ">= 0" }, locked: [built])

    _, there, = build(File.join(root, "exe/my_app"))
    _, here, status = cross(root, "x86_64-linux", host: "arm64-darwin-25")

    assert_equal 1, status
    refusal = there.lines.grep(/libxml2/)
    refute_empty refusal
    assert_equal refusal, here.lines.grep(/libxml2/)
  end

  def test_an_app_of_ruby_alone_is_built_for_linux_on_another_computer
    root = pure_project

    %w[x86_64-linux aarch64-linux x86_64-linux-musl aarch64-linux-musl].each do |target|
      computer = (target == "aarch64-linux") ? "x86_64-linux" : "arm64-darwin-25"

      out, err, status = cross(root, target, host: computer)

      assert_equal [0, "#{absolute("dist/MyApp-#{target}.tar.gz")}\n"], [status, out], "#{computer}: #{err}"
      assert_includes File.read(File.join(@dir, "dist/MyApp-#{target}/fledge.cfg")), "for #{target}:"
    end
  end

  # Fledge writes a .deb itself, so the same app's package has the same
  # bytes wherever it is built, and only what no computer but the app's can
  # write is left out.
  def test_a_deb_is_written_for_a_linux_app_on_every_computer_with_the_same_bytes
    root = pure_project
    File.write(File.join(root, "fledge.kdl"), "kind \"windowed\"\nidentifier \"com.example.MyApp\"\ninstallers \"deb\"\n")

    built = %w[x86_64-linux arm64-darwin-25].map do |computer|
      out, err, status = cross(root, "x86_64-linux", host: computer)

      assert_equal 0, status, err
      refute_includes err, "installer"
      deb = File.join(@dir, "dist/MyApp-x86_64-linux.deb")
      assert_equal absolute("dist/MyApp-x86_64-linux.deb"), out.lines.last.chomp
      assert_path_exists "#{deb}.sha256"
      File.binread(deb)
    end

    assert_equal(*built)
    cross(root, "x86_64-linux", env: { "SOURCE_DATE_EPOCH" => "1700000000" })
    assert_equal [1_700_000_000], entries(File.join(@dir, "dist/MyApp-x86_64-linux.deb")).map(&:time).uniq
  end

  # A console app's .deb and .rpm, with its command in /usr/bin, are the same
  # bytes from a Linux computer, a Mac, and Windows, whose disk keeps no link.
  def test_a_console_apps_packages_have_the_same_bytes_on_every_computer
    root = pure_project
    File.write(File.join(root, "fledge.kdl"), "name \"my-app\"\ninstallers \"deb\" \"rpm\"\ndescription \"x\"\n" \
      "publisher \"x\"\nlicense \"MIT\"\nhomepage \"https://example.com\"\n")
    # No file of the project's is executable, so that a Linux computer and a
    # Mac played on Windows, whose disk keeps no such bit, read what they
    # would on their own disks. The next test has git keep one.
    File.chmod(0o644, File.join(root, "exe/my_app"))

    built = ["x86_64-linux", "arm64-darwin-25", WINDOWS].map do |computer|
      out, err, status = cross(root, "x86_64-linux", host: computer)

      assert_equal 0, status, "#{computer}: #{err}"
      deb = File.join(@dir, "dist/my-app-x86_64-linux.deb")
      rpm = File.join(@dir, "dist/my-app-x86_64-linux.rpm")
      assert_equal %w[deb rpm].map { |format| "#{absolute("dist/my-app-x86_64-linux.#{format}")}\n" }, out.lines.last(2)
      assert_equal ["2", "../lib/my-app/my-app"], [installed(deb, "./usr/bin/my-app").type, installed(deb, "./usr/bin/my-app").link]
      assert_equal 0o755, installed(deb, "./usr/lib/my-app/my-app").mode
      assert_equal "../lib/my-app/my-app", installed_file(rpm, "/usr/bin/my-app").link
      [deb, rpm].map { |path| File.binread(path) }
    end

    assert_equal 1, built.uniq.size
  end

  # A Windows disk keeps no executable bit and no link, so a package takes
  # the runtime's from the runtime, and the project's from git.
  def test_packages_made_on_windows_keep_executable_files_and_links
    root = pure_project
    File.write(File.join(root, "fledge.kdl"), "kind \"windowed\"\nidentifier \"com.example.MyApp\"\ninstallers \"deb\" \"rpm\"\n")
    File.write(File.join(root, "start.sh"), "#!/bin/sh\n")
    File.write(File.join(root, "latest"), "start.sh")
    FakeRepo.git(root, "init", "--quiet")
    FakeRepo.git(root, "add", ".")
    FakeRepo.git(root, "update-index", "--chmod=+x", "start.sh")
    blob = FakeRepo.git(root, "hash-object", "-w", "latest").strip
    FakeRepo.git(root, "update-index", "--cacheinfo", "120000,#{blob},latest")

    _, err, status = cross(root, "x86_64-linux", host: WINDOWS)

    assert_equal 0, status, err
    deb = File.join(@dir, "dist/MyApp-x86_64-linux.deb")
    app = "./usr/lib/com.example.myapp"
    assert_equal 0o755, installed(deb, "#{app}/app/start.sh").mode
    assert_equal 0o755, installed(deb, "#{app}/MyApp").mode
    assert_equal ["2", "start.sh"], [installed(deb, "#{app}/app/latest").type, installed(deb, "#{app}/app/latest").link]
    rpm = File.join(@dir, "dist/MyApp-x86_64-linux.rpm")
    app = app.delete_prefix(".")
    assert_equal [0o100755] * 2, [installed_file(rpm, "#{app}/app/start.sh").mode, installed_file(rpm, "#{app}/MyApp").mode]
    assert_equal [0o120777, "start.sh"], [installed_file(rpm, "#{app}/app/latest").mode, installed_file(rpm, "#{app}/app/latest").link]
  end

  APPIMAGE = "kind \"windowed\"\nidentifier \"com.example.MyApp\"\n" \
    "accept-additional-license-obligations { opt-in-components }\n"

  MKSQUASHFS = "which takes mksquashfs 4.4 or newer, from squashfs-tools, such as with brew install squashfs or " \
    "sudo apt install squashfs-tools, and this computer has none"

  # The build of the Linux app at +target+ on +computer+, which has a
  # mksquashfs on its PATH when +mksquashfs+, and the app.
  def linux_build(computer, target = "x86_64-linux", mksquashfs: true, installers: "")
    root = pure_project
    File.write(File.join(root, "fledge.kdl"), "#{APPIMAGE}#{installers}")
    bin = File.join(@dir, "bin")
    FileUtils.mkdir_p(bin)
    File.write(File.join(bin, "mksquashfs"), "") if mksquashfs
    build = Fledge::CrossBuild.new(computer: Fledge::Platform.find(computer), target: Fledge::Platform.find(target), env: { "PATH" => bin })
    [build, Fledge::App.at(File.join(root, "exe/my_app"))]
  end

  # mksquashfs runs on macOS and Linux, whatever processor and C library
  # the app is for.
  def test_an_appimage_is_written_on_macos_and_other_linuxes_that_have_mksquashfs
    [%w[arm64-darwin x86_64-linux], %w[x86_64-linux aarch64-linux], %w[x86_64-linux x86_64-linux-musl], %w[aarch64-linux-musl x86_64-linux]].each do |computer, target|
      build, app = linux_build(computer, target)

      assert_includes build.installers(app), "appimage", "#{computer} to #{target}"
      assert_nil build.left_out(app)
    end
  end

  # A default that this computer can't write is left out, and said to be.
  def test_an_appimage_of_the_defaults_is_left_out_where_it_cant_be_written
    {
      { mksquashfs: false } => ["arm64-darwin", MKSQUASHFS],
      {} => ["x64-mingw-ucrt", "which fledge build writes for x86_64-linux only on macOS or Linux"],
    }.each do |options, (computer, why)|
      build, app = linux_build(computer, **options)

      assert_equal [], build.installers(app), computer
      assert_equal "Left out the appimage installer, #{why}.", build.left_out(app)
    end
  end

  def test_a_listed_appimage_that_cant_be_written_stops_the_build
    {
      { mksquashfs: false } => ["arm64-darwin", "#{MKSQUASHFS}. Install it, or take appimage out of installers."],
      {} => ["x64-mingw-ucrt", "which fledge build writes for x86_64-linux only on macOS or Linux. Build there, or take appimage out of installers."],
    }.each do |options, (computer, says)|
      build, app = linux_build(computer, installers: "installers appimage deb\n", **options)

      error = assert_raises(Fledge::Error) { build.check(app, Fledge::CLI::Build::Options.new(out: "dist", path: "."), sign_command: nil) { nil } }

      assert_equal "fledge.kdl's installers has appimage, #{says}", error.message
    end
  end

  def test_a_signature_asked_for_a_linux_app_is_refused_not_left_out
    root = pure_project
    {
      [%w[--sign me], {}] => "--sign signs apps for macOS and Windows; a Linux app carries no signature for its system to check, " \
        "so build it without --sign",
      [%w[--sign-command sign.cmd], {}] => "--sign-command signs Windows apps; on macOS sign with --sign IDENTITY, and a Linux app carries no " \
        "signature for its system to check",
      [[], { "FLEDGE_SIGN_COMMAND" => "sign.cmd %1" }] => "FLEDGE_SIGN_COMMAND is set, and a Linux app carries no signature for its system " \
        "to check, so the command would sign nothing. Unset it to build the app.",
    }.each do |(argv, env), message|
      _, err, status = cross(root, "x86_64-linux", *argv, host: "arm64-darwin-25", env:)

      assert_equal [1, "fledge build: #{message}\n"], [status, err], argv.inspect
    end
  end
end
