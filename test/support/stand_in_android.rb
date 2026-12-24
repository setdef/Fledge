# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "zip"
require_relative "stand_in_program"

# Stand-ins for an Android runtime and an NDK, enough for a build's
# targets to be found (Fledge::MobileExtensions::Targets), in a folder of
# the test's own, @dir, with the build's work folder in it, @work.
module StandInAndroid
  def setup
    super
    @dir = Fledge::LongPath.of(Dir.mktmpdir)
    @work = File.join(@dir, "work")
  end

  def teardown
    FileUtils.rm_rf(@dir)
    super
  end

  # A runtime's folder: each ABI's rbconfig.rb, which records the NDK's
  # compiler it was built with, and Outfit's AAR with +members+ besides
  # each ABI's libruby.so.
  def stand_in_android_runtime(members: {})
    tree = File.join(@dir, "runtime")
    Fledge::MobileExtensions::Targets::ANDROID_ABIS.each_key do |arch|
      Fledge::Entry.file("lib/ruby/4.1.0/#{arch}/rbconfig.rb", "CONFIG[\"CC\"] = \"#{arch}34-clang\"\n").write_into(tree)
    end
    libraries = Fledge::MobileExtensions::Targets::ANDROID_ABIS.values.to_h { |abi| ["jni/#{abi}/libruby.so", "libruby of #{abi}"] }
    Zip::OutputStream.open(File.join(tree, "OutfittedRuby.aar")) do |zip|
      libraries.merge(members).each do |name, content|
        zip.put_next_entry(name)
        zip << content
      end
    end
    tree
  end

  # An NDK for the computer +host+, in a folder of the test's own: each
  # ABI's compiler, clang itself, which names its resource folder, and
  # llvm-strip, named as that computer's NDK names them.
  def stand_in_ndk(host, root: File.join(@dir, "ndk"))
    platform = Fledge::Platform.find(host)
    ndk = Fledge::MobileExtensions::NDK.new(root, host: platform)
    Fledge::MobileExtensions::Targets::ANDROID_ABIS.each_key do |arch|
      File.join(ndk.bin, "#{arch}34-clang").then { |path| Fledge::Entry.file(File.basename(path), "").write_into(File.dirname(path)) }
    end
    StandInProgram.write(File.join(ndk.bin, platform.executable("clang")), "puts #{File.join(root, 'resource').dump}\n")
    Fledge::Entry.file(platform.executable("llvm-strip"), "strips", mode: 0o755).write_into(ndk.bin)
    ndk
  end

  # The targets of the stand-in runtime with +ndk+, by their ABI.
  def android_targets(ndk)
    Fledge::MobileExtensions::Targets.new(work: @work).call(stand_in_android_runtime, ndk).to_h { |target| [target.abi, target] }
  end

  # Yields with no program on the PATH, and a stand-in that runs there
  # loads no Bundler, whose setup would look for Git on it.
  def without_path
    kept = ENV.to_h.slice("PATH", "RUBYOPT")
    ENV.update("PATH" => File.join(@dir, "no-programs"), "RUBYOPT" => nil)
    yield
  ensure
    ENV.update(kept) if kept
  end
end
