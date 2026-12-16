# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "fileutils"
require "open3"
require_relative "mobile"

class RuntimeBuilder
  # Android: Outfit's ruby for arm64-v8a and x86_64 phones and emulators
  # (ADR 110), whole and as its release publishes it, and beside it
  # Fledge's own library, FledgeRuby.aar, built with the NDK's compilers
  # against Outfit's libruby.so.
  #
  # Outfit's files keep their paths: OutfittedRuby.aar, which holds
  # libruby.so and each of Ruby's extensions for each ABI as a native
  # library, outfit.links, which lists where in Ruby's tree each answers to,
  # lib/ruby, libexec/cert.pem, and include/. Fledge's AAR holds, for each
  # ABI, libfledgeruby.so, the embedding API (runtime/mobile/) linked
  # against libruby.so, and the runtime's ruby program,
  # libfledgerubyexe.so, linked against libfledgeruby.so, with the Java
  # class org.setdef.fledge.FledgeRuby, which an app's host calls by name.
  # An app puts lib/ and libexec/ with its own code in one asset, which the
  # Java class unpacks on the first launch of each installed version.
  class Android < Recipe
    # The libraries Android itself provides that Fledge's libraries may
    # need.
    SYSTEM = /\A(?:libc|libm|libdl|liblog)\.so\z/

    # Outfit's library for Ruby, in each ABI's folder of its AAR.
    LIBRUBY = "libruby.so"

    # Outfit's AAR, which the runtime keeps as released.
    OUTFIT_AAR = "OutfittedRuby.aar"

    # Fledge's AAR.
    AAR = "FledgeRuby.aar"

    # The file at the runtime's top that lists, for each ABI, each of
    # Ruby's native libraries in OUTFIT_AAR and its path under the app's
    # Ruby, as Outfit's release has it.
    OUTFIT_LINKS = "outfit.links"

    # Where the embedding API's C lives.
    MOBILE = Mobile::MOBILE

    # The functions libfledgeruby.so exports: the embedding API's, the
    # JNI functions Java finds by name, and the ruby program's main
    # (runtime/mobile/ruby_program.c), which libfledgerubyexe.so calls.
    EXPORTS = File.join(MOBILE, "android", "exports.map")

    # Play requires every native library of a 64-bit app to load on
    # devices with 16 KB pages from 2027-02-01; NDK r28 and later align
    # every LOAD segment so by default, and the link says so anyway.
    PAGE = 16_384

    # The runtime's ruby program in each ABI's folder of native
    # libraries, named as the package installer extracts only lib*.so.
    PROGRAM = "libfledgerubyexe.so"

    def hosts
      @builder.platform.hosts
    end

    def build(stage)
      OutfitArchive.new(@builder).unpack(stage)
      libraries = @builder.platform.targets.to_h { |target| [target, link(target, stage)] }
      FileUtils.cp(File.join(MOBILE, "fledge_ruby.h"), File.join(stage, "include"))
      pack_aar(libraries, File.join(stage, AAR))
    end

    # The NDK's own LLVM tools, which read the Android runtime's every
    # file for the license audit.
    def readers
      Fledge::Binary::Readers.llvm(tools)
    end

    # The NDK, unpacked from its pinned download into the build folder,
    # and checked to be the revision runtime/sources.yml names.
    private def ndk
      @ndk ||= begin
        ndk = @builder.sources.fetch("mobile").fetch("ndk")
        host = ndk.fetch("hosts").fetch(@builder.host.name)
        zip = @builder.fetch(host.fetch("url"), host.fetch("sha256"))
        tools = File.join(@build_dir, "tools")
        root = File.join(tools, "android-ndk-#{ndk.fetch('version')}")
        @builder.run("unzip", "-q", "-o", zip, "-d", tools) unless File.file?(File.join(root, "source.properties"))
        revision = File.read(File.join(root, "source.properties"))[/^Pkg\.Revision = (\S+)/, 1]
        raise "#{root} is NDK #{revision}, not #{ndk.fetch('revision')}" unless revision == ndk.fetch("revision")

        root
      end
    end

    private def tools
      prebuilt = Dir.glob(File.join(ndk, "toolchains", "llvm", "prebuilt", "*")).first or raise "#{ndk} has no LLVM toolchain"
      File.join(prebuilt, "bin")
    end

    private def compiler(target)
      File.join(tools, "#{target.triple}#{Mobile::ANDROID_API}-clang")
    end

    # libfledgeruby.so for +target+, linked against Outfit's libruby.so
    # (extracted from the AAR for the link alone, since Outfit's copy is
    # the one the app carries), with a run path of its own folder, where
    # the ruby program, which runs outside the app's library namespace,
    # finds Ruby's library beside it; and the ruby program, linked
    # against it. Returns both.
    private def link(target, stage)
      folder = File.join(@build_dir, target.name, "package")
      FileUtils.rm_rf(folder)
      FileUtils.mkdir_p(folder)
      cc = compiler(target)
      flags = compile_flags(stage, target)
      api_sources.each do |source|
        @builder.run(cc, "--analyze", "-Xclang", "-analyzer-werror", *flags, source, "-o", File.join(folder, "analysis.plist"))
      end
      library = File.join(folder, "libfledgeruby.so")
      @builder.run(cc, "-shared", "-fPIC", "-O2", *flags, *api_sources, "-L#{outfit_library(target, stage)}", "-lruby",
        "-Wl,-soname,libfledgeruby.so", "-Wl,--version-script=#{EXPORTS}", "-Wl,-rpath,$ORIGIN", "-Wl,-z,max-page-size=#{PAGE}",
        "-llog", "-ldl", "-o", library)
      @builder.run(File.join(tools, "llvm-strip"), "--strip-unneeded", library)
      check(library, also: LIBRUBY)
      [library, program(cc, flags, folder)]
    end

    # The folder that holds Outfit's libruby.so for +target+'s ABI, taken
    # out of OUTFIT_AAR.
    private def outfit_library(target, stage)
      folder = File.join(@build_dir, target.name, "outfit")
      FileUtils.mkdir_p(folder)
      entry = "jni/#{target.abi}/#{LIBRUBY}"
      bytes, status = Open3.capture2("unzip", "-p", File.join(stage, OUTFIT_AAR), entry, binmode: true)
      raise "unzip could not read #{entry} from #{OUTFIT_AAR}" unless status.success?

      File.binwrite(File.join(folder, LIBRUBY), bytes)
      folder
    end

    # The runtime's ruby program for one ABI, PROGRAM, which RbConfig.ruby
    # names through the link android.c makes: a position-independent
    # executable whose main function is in libfledgeruby.so, which it
    # finds beside itself, where the package installer extracts both,
    # through its run path ($ORIGIN, which bionic expands), so that it
    # carries no second copy of the embedding API.
    private def program(cc, flags, folder)
      source = File.join(MOBILE, "ruby_program.c")
      executable = File.join(folder, PROGRAM)
      @builder.run(cc, "--analyze", "-Xclang", "-analyzer-werror", *flags, source, "-o", File.join(folder, "analysis.plist"))
      @builder.run(cc, "-fPIE", "-pie", "-O2", *flags, source, "-L#{folder}", "-lfledgeruby", "-Wl,-rpath,$ORIGIN",
        "-Wl,-z,max-page-size=#{PAGE}", "-o", executable)
      @builder.run(File.join(tools, "llvm-strip"), "--strip-unneeded", executable)
      check(executable, also: "libfledgeruby.so")
      runpath = @builder.capture(File.join(tools, "llvm-readelf"), "-dW", executable)[/\(RUNPATH\)\s+Library runpath: \[([^\]]*)\]/, 1]
      raise "#{executable} does not look for libfledgeruby.so beside itself: its run path is #{runpath.inspect}" unless runpath == "$ORIGIN"

      executable
    end

    # The embedding API's sources (runtime/mobile/): its C, the logcat
    # and JNI half (android.c), and the launcher's locale.c, each checked
    # by clang's static analyzer with the launcher's warnings as errors.
    private def api_sources
      [
        File.join(MOBILE, "fledge_ruby.c"),
        File.join(MOBILE, "output.c"),
        File.join(MOBILE, "android.c"),
        File.join(MOBILE, "library_links.c"),
        File.join(MOBILE, "commands.c"),
        File.join(Recipe::LAUNCHER, "locale.c"),
        File.join(Recipe::LAUNCHER, "config.c"),
        File.join(Recipe::LAUNCHER, "bundler.c"),
      ]
    end

    # What the compiler is told for +target+: Outfit's headers, in the
    # runtime at +stage+.
    private def compile_flags(stage, target)
      headers = Mobile.ruby_headers(stage)
      arch = File.join(headers, target.ruby_platform)
      raise "#{headers} has no #{target.ruby_platform} configuration" unless File.directory?(arch)

      ["-std=gnu11", *WARNINGS, "-isystem", arch, "-isystem", headers, "-I", MOBILE, "-I", Recipe::LAUNCHER]
    end

    # Fails unless +library+ needs only Android's own libraries and +also+,
    # and every LOAD segment of it is aligned for 16 KB pages.
    private def check(library, also: nil)
      readelf = File.join(tools, "llvm-readelf")
      needed = @builder.capture(readelf, "-dW", library).scan(/\(NEEDED\)\s+Shared library: \[([^\]]+)\]/).flatten
      foreign = needed.grep_v(SYSTEM) - [also]
      raise "#{library} needs libraries Android does not provide: #{foreign.join(', ')}" unless foreign.empty?

      alignments = @builder.capture(readelf, "-lW", library).lines.grep(/\A\s*LOAD\s/).map { |line| Integer(line.split.last) }
      raise "#{library} has a LOAD segment aligned to less than #{PAGE} bytes: #{alignments}" if alignments.empty? || alignments.min < PAGE
    end

    # The AAR, packed by the Android Gradle plugin from the Java class in
    # runtime/mobile/android/ and each ABI's library and ruby program,
    # with the pinned Gradle, its project files and caches kept out of the
    # repository, and tried a second time when a repository answered 404
    # for a file Maven Central holds (GradleBuild.with_a_second_try).
    private def pack_aar(libraries, aar)
      require_relative "../gradle_build"
      require_relative "../gradle_dependencies"
      jni = File.join(@build_dir, "jniLibs")
      libraries.each do |target, files|
        FileUtils.mkdir_p(File.join(jni, target.abi))
        FileUtils.cp(files, File.join(jni, target.abi))
      end
      out = File.join(@build_dir, "gradle")
      log = File.join(out, "gradle.log")
      FileUtils.mkdir_p(out)
      File.write(log, "")
      packed = GradleBuild.with_a_second_try(log, step: "Gradle assembleRelease of the AAR project") do
        @builder.run(gradle, "--no-daemon", "--info", *GradleDependencies.offline_arguments, "--project-dir", File.join(MOBILE, "android"), "--project-cache-dir",
          File.join(out, "cache"), "assembleRelease", "-Pfledge.jniLibs=#{jni}", "-Pfledge.buildDir=#{File.join(out, 'build')}",
          "-Pfledge.agp=#{@builder.sources.fetch('mobile').fetch('agp')}", out: [log, "a"], err: %i[child out])
        true
      rescue RuntimeError
        false
      end
      raise "Gradle did not pack the AAR (#{log}):\n#{GradleBuild.failure(File.read(log))}" unless packed

      built = Dir.glob(File.join(out, "build", "outputs", "aar", "*-release.aar"))
      raise "Gradle built no single AAR: #{built}" unless built.size == 1

      FileUtils.cp(built.first.to_s, aar)
    end

    # The pinned Gradle, unpacked from its download into the build folder.
    private def gradle
      gradle = @builder.sources.fetch("mobile").fetch("gradle")
      zip = @builder.fetch(gradle.fetch("url"), gradle.fetch("sha256"))
      tools = File.join(@build_dir, "tools")
      home = File.join(tools, "gradle-#{gradle.fetch('version')}")
      @builder.run("unzip", "-q", "-o", zip, "-d", tools) unless File.directory?(home)
      File.join(home, "bin", "gradle")
    end
  end
end
