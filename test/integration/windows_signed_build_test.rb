# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/stand_in_signer"
require_relative "../support/windowed_apps"
require "digest"
require "open3"

# A whole Windows build signed by its developer's own command (fledge
# build --sign-command), on Windows, with the Windows runtimes,
# through fledge build as a developer runs it, in a process of its own.
# The command is the stand-in of test/support/stand_in_signer.rb.
# test/sign_command_test.rb covers Fledge::SignCommand itself.
#
# The tests run on the default runtime, and again on the opt-in runtime
# (WindowsSignedOptInBuildTest), whose makensis writes the setup program
# with another compression module, and signs it as it writes it.
class WindowsSignedBuildTest < Minitest::Test
  EXE = File.expand_path("../../exe/fledge", __dir__)
  LIB = File.expand_path("../../lib", __dir__)

  # A whole build, on Windows, through fledge build as a developer runs
  # it: every PE file of the app, then the uninstaller makensis writes,
  # then the setup program, then the MSIX package, each once; what the
  # archive holds and the installers are what was signed, and each
  # checksum is of the signed installer. FLEDGE_SIGN_COMMAND gives the
  # command as the option would.
  def test_a_windows_build_signs_its_files_then_the_uninstaller_then_the_installers
    runtimes = windows_runtimes
    StandInSigner.with do |signer, signed|
      Dir.mktmpdir do |dir|
        out, err, status = fledge(runtimes, dir, { "FLEDGE_SIGN_COMMAND" => "\"#{signer}\" %1" })
        assert_predicate status, :success?, err

        archive, setup, msix = out.lines.map { |line| File.expand_path(line.chomp, dir) }
        folder = archive.delete_suffix(".zip")
        files = Fledge::WindowsSigning.files(folder).map { |path| Fledge::Nsis.host_path(path) }
        *programs, uninstaller, setup_signed, msix_signed = signed.call
        assert_equal files, programs
        refute_includes files, uninstaller
        assert_match(/\.tmp\z|uninst/i, uninstaller)
        assert_equal [Fledge::Nsis.host_path(setup), Fledge::Nsis.host_path(msix)], [setup_signed, msix_signed]
        [setup, msix].each do |installer|
          assert File.binread(installer).end_with?(StandInSigner::MARKER), "#{File.basename(installer)} is the one signed"
          assert_equal Digest::SHA256.file(installer).hexdigest, File.read("#{installer}.sha256").split.first
        end

        Fledge::Archive.unpack(archive, into: File.join(dir, "unpacked"))
        program = File.join(dir, "unpacked", File.basename(folder), "Hello Window.exe")
        assert File.binread(program).end_with?(StandInSigner::MARKER), "the archive holds the signed program"
      end
    end
  end

  # makensis runs the command on the setup program; one that fails there
  # fails the build, naming the setup program.
  def test_a_windows_build_whose_setup_program_will_not_sign_names_it
    runtimes = windows_runtimes
    StandInSigner.with(fail_on: "-setup.exe") do |signer, _|
      Dir.mktmpdir do |dir|
        out, err, status = fledge(runtimes, dir, {}, "--sign-command", "\"#{signer}\" %1")

        assert_equal [1, ""], [status.exitstatus, out]
        assert_includes err, "fledge build: the signing command failed on Hello Window-#{Fledge::Platform.local}-setup.exe (exit 3)"
      end
    end
  end

  # Whether the build is on the opt-in runtime, which a project that opts
  # in builds on.
  def opt_in? = false

  # Runs fledge build on test/fixtures/windowed_app, or its copy that
  # doesn't opt in, into +dir+ with +env+ and +arguments+, and returns its
  # output, its errors, and its status.
  private def fledge(runtimes, dir, env, *)
    project = opt_in? ? WindowedApps.opt_in : WindowedApps.default(File.join(dir, "window"))
    Open3.capture3({ "FLEDGE_RUNTIME_DIR" => runtimes }.merge(env), RbConfig.ruby, "-I", LIB, EXE, "build", *,
      "-o", File.join(dir, "dist"), project, chdir: dir)
  end

  # The folder of runtimes with the runtime this Windows computer builds
  # on, its default runtime or its opt-in one (#opt_in?), or a skip, or a
  # failure where FLEDGE_REQUIRE_RUNTIME is set.
  private def windows_runtimes
    runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.expand_path("../../tmp/runtime", __dir__))
    skip "a Windows app is built on Windows, with a Windows runtime" unless Gem.win_platform?

    name = Fledge::Runtimes.file_name(Fledge::Platform.local, opt_in: opt_in?)
    return runtimes if File.file?(File.join(runtimes, name))

    message = "no #{name} in #{runtimes}; run bundle exec rake runtime"
    flunk message if ENV["FLEDGE_REQUIRE_RUNTIME"]
    skip message
  end
end

# WindowsSignedBuildTest's tests, on the opt-in runtime.
class WindowsSignedOptInBuildTest < WindowsSignedBuildTest
  def opt_in? = true
end
