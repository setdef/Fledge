# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/gems"
require_relative "support/recorded_commands"

# What a signed Mac app's .gem files have, with a codesign that adds a line to
# each file. test/integration/mac_signing_gem_files_test.rb has the real one.
class MacSigningGemFilesTest < Minitest::Test
  include RecordedCommands

  CODE = Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib])
  SIGNED = "#{CODE}signed\n".b.freeze
  OBJECT = [0xFEEDFACF, 0x0100000C, 0, 1].pack("V4").freeze
  SEAL = "Swift.app/Contents/_CodeSignature/CodeResources"

  def setup
    @dir = Dir.mktmpdir
    @app = File.join(@dir, "app")
    @log = StringIO.new
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # Installs a gem with +files+ in the app, in the Ruby folder below +under+.
  def install(name, files, under: "", platform: "arm64-darwin")
    built = FakeGem.build(@dir, name, platform:, files:)
    yield built if block_given?
    package = Fledge::GemPackage.new(built.path)
    gems = "#{under}lib/ruby/gems/4.1.0+5"
    [*package.entries(gems), package.gem_file(gems)].each { |entry| entry.write_into(@app) }
    built
  end

  def installed(built, path) = File.join(@app, "lib/ruby/gems/4.1.0+5/gems", File.basename(built.path, ".gem"), path)

  def carried(built, under: "") = File.join(@app, "#{under}lib/ruby/gems/4.1.0+5/cache", built.file_name)

  def contents(built, **) = Fledge::GemPackage.new(carried(built, **)).contents

  # Signs the app, and gives each run of codesign that signs.
  def sign(identity = "-", grant: nil)
    recorded = recording_commands(answer: lambda { |*command|
      next "" if command.include?("--verify")

      command.drop(command.index("--entitlements") + 2).each { |path| seal(path) }
    }) { Fledge::MacSigning.new(identity, log: @log, grant:).sign_folder(@app) }
    recorded.runs.reject { |command| command.include?("--verify") }
  end

  # codesign signs a bundle whose program it is given.
  def seal(path)
    File.binwrite(path, "signed\n", mode: "ab")
    return unless path.include?(".app/Contents/MacOS/")

    seal = File.join(File.dirname(path, 2), "_CodeSignature", "CodeResources")
    FileUtils.mkdir_p(File.dirname(seal))
    File.write(seal, "sealed")
  end

  def test_the_code_in_a_gem_file_is_the_code_that_its_installed_copy_has
    files = { "lib/swift.bundle" => CODE, "lib/swift.rb" => "# swift\n", "lib/swift.o" => OBJECT }
    swift = install("swift", files)

    runs = sign

    assert_equal files.merge("lib/swift.bundle" => SIGNED), contents(swift)
    assert_equal SIGNED, File.binread(installed(swift, "lib/swift.bundle"))
    assert_equal 1, runs.size
    assert_empty @log.string
  end

  # The build took run paths out of the installed copy, which are the
  # author's in the .gem file.
  def test_a_file_that_the_build_changed_is_signed_in_the_gem_file_as_its_author_has_it
    swift = install("swift", { "lib/swift.bundle" => CODE, "lib/other.bundle" => CODE })
    edited = Binaries.macho(needed: %w[/usr/lib/libz.1.dylib])
    File.binwrite(installed(swift, "lib/swift.bundle"), edited)

    runs = sign

    assert_equal({ "lib/swift.bundle" => SIGNED, "lib/other.bundle" => SIGNED }, contents(swift))
    assert_equal "#{edited}signed\n".b, File.binread(installed(swift, "lib/swift.bundle"))
    options = runs.map { |command| command.take_while { |word| !word.start_with?(@dir, Dir.tmpdir) } }
    assert_equal [2, 1], [runs.size, options.uniq.size]
  end

  # The .gem file is what gem pristine would put the file back from.
  def test_a_file_that_the_app_lacks_is_signed_in_the_gem_file_too
    swift = install("swift", { "lib/swift.bundle" => CODE })
    File.delete(installed(swift, "lib/swift.bundle"))

    sign

    assert_equal({ "lib/swift.bundle" => SIGNED }, contents(swift))
  end

  # A program published in a gem for every platform is code too, and Ruby is
  # one folder down in some apps.
  def test_a_gem_for_every_platform_is_signed_too
    watch = install("watch", { "bin/watch" => CODE }, under: "ruby/", platform: "ruby")

    sign

    assert_equal({ "bin/watch" => SIGNED }, contents(watch, under: "ruby/"))
  end

  def test_a_gem_file_without_code_that_is_signed_stays_as_it_came
    plain = install("plain", { "lib/plain.rb" => "" })
    objects = install("objects", { "lib/a.o" => OBJECT })

    sign

    [plain, objects].each { |built| assert_equal File.binread(built.path), File.binread(carried(built)) }
  end

  # A bundle's signature is in its program and in a file beside it.
  def test_a_gem_file_has_the_seal_of_each_bundle_in_it
    swift = install("swift", { "Swift.app/Contents/MacOS/Swift" => CODE, "Swift.app/Contents/Info.plist" => "<plist/>" })
    made = installed(swift, "ext/Made.app/Contents/_CodeSignature/CodeResources")
    FileUtils.mkdir_p(File.dirname(made))
    File.write(made, "a bundle that the gem's build made")

    sign

    assert_equal({ "Swift.app/Contents/MacOS/Swift" => SIGNED, "Swift.app/Contents/Info.plist" => "<plist/>", SEAL => "sealed" }, contents(swift))
  end

  def test_the_seal_that_a_bundle_came_with_is_replaced
    swift = install("swift", { "Swift.app/Contents/MacOS/Swift" => CODE, SEAL => "the author's" })

    sign

    assert_equal({ "Swift.app/Contents/MacOS/Swift" => SIGNED, SEAL => "sealed" }, contents(swift))
  end

  # A signature that gem cert's owner made says that the file is as its author
  # made it.
  def test_the_developer_learns_whose_signature_a_gem_file_lost
    signed = -> (built) { File.open(built.path, "r+b") { |io| add_signature(io) } }
    %w[swift heron].each { |name| install(name, { "lib/#{name}.bundle" => CODE }, &signed) }
    untouched = install("plain", { "lib/plain.rb" => "" }, &signed)

    sign

    assert_equal "Leaving the signatures that authors made with gem cert out of the app's .gem files of heron 1.0.0, swift 1.0.0: " \
      "signing the code in a .gem file changes the file, so its author's signature no longer fits it\n", @log.string
    assert_equal File.binread(untouched.path), File.binread(carried(untouched))
  end

  def add_signature(io)
    io.seek(-1024, IO::SEEK_END)
    Gem::Package::TarWriter.new(io) { |tar| tar.add_file("data.tar.gz.sig", 0o444) { |file| file.write("signature") } }
  end

  Grant = Struct.new(:code, :program, :programs, :profile)

  # A file of a gem's that has the name of the app's program is no program of
  # the app's.
  def test_the_code_in_a_gem_file_has_the_entitlements_of_the_apps_other_code
    swift = install("swift", { "swift" => CODE, "x" => "1" })
    File.write(installed(swift, "x"), "2")
    lists = []
    recording_commands(answer: -> (*command) { command.include?("--verify") || lists.push(Fledge::PropertyList.read(File.binread(command.fetch(command.index("--entitlements") + 1)))) }) do
      Fledge::MacSigning.new("-", grant: Grant.new({ "code" => true }, { "program" => true }, %w[swift])).sign_folder(@app)
    end

    assert_equal [{ "code" => true }] * 2, lists
  end
end
