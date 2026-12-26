# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/binaries"
require_relative "../support/stand_in_program"
require_relative "../support/stand_in_signer"

# Fledge::SignCommand running a signing command on an app's files, with
# this computer's shell: the
# stand-in of test/support/stand_in_signer.rb, a .cmd file on Windows
# and a shell script elsewhere, which records each path and marks each
# file. No agent has a certificate in a cloud signing service.
class SignCommandSignerTest < Minitest::Test
  # Once for each PE file, in the order of their paths, and for nothing
  # else: not a text file, nor a Mach-O file with a Windows name.
  def test_each_pe_file_is_signed_once_in_order
    StandInSigner.with do |signer, signed|
      Dir.mktmpdir do |dir|
        folder = app(dir)

        Fledge::SignCommand.new("\"#{signer}\" %1").sign_folder(folder)

        expected = %w[Hello.exe lib/ruby.dll lib/ruby/ext.so].map { |path| Fledge::Nsis.host_path(File.join(folder, path)) }
        assert_equal expected, signed.call
        assert_equal Fledge::WindowsSigning.files(folder).map { |path| Fledge::Nsis.host_path(path) }, expected
        assert File.binread(File.join(folder, "Hello.exe")).end_with?(StandInSigner::MARKER)
        refute File.binread(File.join(folder, "lib/fake.dll")).end_with?(StandInSigner::MARKER)
      end
    end
  end

  # A command that does not exit 0 stops at that file and fails the build
  # naming it, with what the command said, but never the command itself,
  # which may carry a secret (eSigner's CodeSignTool takes a password).
  def test_a_failing_command_names_the_file_and_never_itself
    StandInSigner.with(fail_on: "ruby.dll") do |signer, signed|
      Dir.mktmpdir do |dir|
        folder = app(dir)

        error = assert_raises(Fledge::Error) { Fledge::SignCommand.new("\"#{signer}\" %1 --password=s3cret").sign_folder(folder) }

        failed = Fledge::Nsis.host_path(File.join(folder, "lib/ruby.dll"))
        assert_match(/\Athe signing command failed on #{Regexp.escape(File.join(folder, 'lib/ruby.dll'))} \(.*exit 3\):\n/, error.message)
        assert_includes error.message, "refused #{failed}"
        refute_includes error.message, "s3cret"
        assert_equal 2, signed.call.size, "nothing after the file that failed"
      end
    end
  end

  # Names that a shell which read them as its own words would run or
  # change. NTFS takes no quote or line break in a name.
  HOSTILE = [
    "a b.dll",
    "a&echo ran.dll",
    "a'b`c$HOME^d.dll",
    "a(1);b,c=d!.dll",
    *(Gem.win_platform? ? [] : ["a\"b.dll", "a\nb.dll", "$(touch ran).dll", "`touch ran`.dll", "%PATH%.dll"]),
  ].freeze

  # The command appends to the file it is given, so a file that grew got
  # there whole, and nothing else in the folder changed or appeared.
  def test_a_name_reaches_the_command_as_it_is
    pe = Binaries.pe(needed: %w[KERNEL32.dll])
    Dir.mktmpdir do |dir|
      HOSTILE.each { |name| File.binwrite(File.join(dir, name), pe) }

      Dir.chdir(dir) { Fledge::SignCommand.new("echo signed>>%1").sign_folder(dir) }

      assert_equal HOSTILE.sort, Dir.children(dir).sort
      HOSTILE.each { |name| assert_operator File.size(File.join(dir, name)), :>, pe.bytesize, name.inspect }
    end
  end

  # The setup program's path holds its app's name and the folder it is built
  # in, which a shell that read them as its own words would run or change.
  # A stand-in for makensis runs the command that signs the uninstaller, as
  # makensis does.
  def test_a_setup_program_and_its_uninstaller_are_signed_whatever_its_path_holds
    skip "cmd.exe runs the command on Windows, where makensis gives it both paths" if Gem.win_platform?

    StandInSigner.with do |signer, signed|
      setup_program("a $(touch ran) \"b\" `touch ran`", "'#{signer}' %1") do |makensis, nsis, to|
        assert_equal to, nsis.write(@tools, makensis:)

        assert_equal ["uninstaller", to], signed.call.each_with_index.map { |path, index| index.zero? ? File.basename(path) : path }
        assert File.binread(to).end_with?(StandInSigner::MARKER)
        refute_path_exists "ran"
      end
    end
  end

  def test_a_setup_program_whose_signing_fails_says_on_which_file
    skip "cmd.exe runs the command on Windows, where makensis says what it returned" if Gem.win_platform?

    { "uninstaller" => "the signing command failed on the uninstaller of App-setup.exe (exit 3)", "App-setup.exe" => "the signing command failed on " }.each do |file, said|
      StandInSigner.with(fail_on: file) do |signer, _|
        setup_program("folder", "'#{signer}' %1 --password=s3cret") do |makensis, nsis, _|
          error = assert_raises(Fledge::Error) { nsis.write(@tools, makensis:) }

          assert error.message.start_with?(said), error.message
          refute_includes error.message, "s3cret"
        end
      end
    end
  end

  MAKENSIS = <<~'RUBY'
    script = File.read(ARGV.last, encoding: "bom|utf-8")
    uninstaller = File.join(File.dirname(ARGV.last), "uninstaller")
    File.write(uninstaller, "MZ")
    system(script[/^!uninstfinalize '(.+)' = 0$/, 1].gsub("%1", uninstaller))
    returned = $?.to_i
    abort "UninstFinalize command returned #{returned}, aborting" unless returned.zero?
    File.binwrite(script[/^OutFile "(.+)"$/, 1].gsub('$\"', '"'), "MZ")
  RUBY

  # Yields a stand-in makensis, the Fledge::Nsis of an app built in the
  # folder named +name+ and signed with +command+, and the path of its setup
  # program. @tools is then a runtime's tools folder.
  private def setup_program(name, command)
    Dir.mktmpdir do |dir|
      dir = File.realpath(dir)
      @tools = File.join(dir, "tools")
      Fledge::Entry.file("nsis/Bin/makensis.exe", "").write_into(@tools)
      folder = File.join(dir, name, "App")
      Fledge::Entry.file("App.exe", "MZ").write_into(folder)
      identity = Fledge::Identity.new(name: "App", kind: "windowed", identifier: "com.example.App", version: "1.0", publisher: nil, copyright: nil,
        icon: nil, description: nil, long_description: nil, homepage: nil, file_associations: [])
      nsis = Fledge::Nsis.new(identity:, folder:, platform: Fledge::Platform.find("x64-mingw-ucrt"), to: "#{folder}-setup.exe",
        signing: Fledge::SignCommand.new(command))
      makensis = StandInProgram.write(File.join(dir, "makensis"), MAKENSIS)
      Dir.chdir(dir) { yield makensis, nsis, "#{folder}-setup.exe" }
    end
  end

  # An app's folder under +dir+: a program, a library, and an extension,
  # each a PE file; a text file; and a Mach-O file named as a library.
  private def app(dir)
    folder = File.join(dir, "Hello-x64-mingw-ucrt")
    FileUtils.mkdir_p(File.join(folder, "lib", "ruby"))
    pe = Binaries.pe(needed: %w[x64-ucrt-ruby340.dll libother.dll])
    %w[Hello.exe lib/ruby.dll lib/ruby/ext.so].each { |path| File.binwrite(File.join(folder, path), pe) }
    File.binwrite(File.join(folder, "lib", "fake.dll"), Binaries.macho(minos: "15.0"))
    File.write(File.join(folder, "lib", "README.txt"), "not code\n")
    folder
  end
end
