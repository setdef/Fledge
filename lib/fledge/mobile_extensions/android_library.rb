# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "../error"

module Fledge
  class MobileExtensions
    # Links <tt>libfledgeext.so</tt>, the shared library an Android app's
    # host may load by name, with the NDK's clang, for one ABI. It holds
    # no code: each extension is a file of its own.
    #
    # Use it through Fledge::MobileExtensions#shared_library.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobileExtensions::AndroidLibrary.new(runner:).call(built, build, into: "jniLibs/x86_64/libfledgeext.so")
    #   # => "jniLibs/x86_64/libfledgeext.so"
    #--
    # SPDX-SnippetEnd
    #++
    class AndroidLibrary
      # The one C file the library links, which declares nothing.
      SOURCE = "/* Written by Fledge: the library a host loads by name, which holds no code. */\n"

      # Creates the linker, which runs its tools with +runner+ (Runner).
      def initialize(runner:)
        @runner = runner
      end

      # Links the library +into+, for the target of +build+, from an
      # empty C file, aligned for 16 KB pages as the runtime's own library
      # is. Returns +into+.
      def call(built, build, into:)
        ndk = built.ndk or raise Error, "only an Android app links a shared library"
        target = build.target
        FileUtils.mkdir_p(File.dirname(into))
        Dir.mktmpdir("fledge-extensions") do |dir|
          source = File.join(dir, "fledgeext.c")
          File.write(source, SOURCE)
          @runner.call(@runner.clean_env, target.environment.fetch("FLEDGE_CC"), "-shared", "-fPIC", "-o", into, source, "-Wl,-z,max-page-size=16384",
            what: "linking #{File.basename(into)} for #{target.name} with #{File.basename(ndk.root)}")
        end
        @runner.call(@runner.clean_env, File.join(ndk.bin, "llvm-strip"), "--strip-unneeded", into, what: "stripping #{File.basename(into)} for #{target.name}")
        into
      end
    end
  end
end
