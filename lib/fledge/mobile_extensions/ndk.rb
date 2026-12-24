# frozen_string_literal: true

require "fileutils"
require_relative "../command"
require_relative "../error"

module Fledge
  class MobileExtensions
    # The Android NDK on this computer, whose clang compiles an app's
    # extensions for Android: the one the developer installed
    # for Android Studio or Gradle, found where Gradle's Android plugin and
    # Google's tools look for it, since Fledge downloads no toolchain onto
    # a developer's computer. Its tools are the very ones Fledge's runtime
    # was built with, from the NDK Google publishes (<tt>runtime/sources.yml</tt>
    # pins it), and any NDK of r26 or later has the same names.
    #
    # Use NDK.find, with the places to look.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   ndk = Fledge::MobileExtensions::NDK.find(Fledge::MobileExtensions::NDK::Places.new, host: Fledge::Platform.local)
    #   ndk.bin # => "/Users/you/Library/Android/sdk/ndk/30.0.16248370/toolchains/llvm/prebuilt/darwin-x86_64/bin"
    #--
    # SPDX-SnippetEnd
    #++
    class NDK
      # The name of NDK's prebuilt toolchain folder for each computer
      # that builds an Android project with extensions: the NDK's Mac
      # toolchain is one program for Intel and Apple silicon alike.
      TAGS = { "arm64-darwin" => "darwin-x86_64", "x86_64-linux" => "linux-x86_64", "x64-mingw-ucrt" => "windows-x86_64" }.freeze

      # The variables that name an NDK, in the order Google's tools prefer
      # them (<tt>ANDROID_NDK_HOME</tt> is the older and deprecated).
      VARIABLES = %w[ANDROID_NDK_ROOT ANDROID_NDK_HOME].freeze

      # The NDK version <tt>sdkmanager</tt> installs that Fledge's
      # runtime is built with, for the message when none is found.
      RECOMMENDED = "30.0.16248370"

      # Where to look for an NDK: the +folder+ a developer named, with the
      # +variable+ that named it, or else the Android SDKs +sdks+, and
      # the SDK Manager's default folders in +home+.
      class Places < Data.define(:folder, :variable, :sdks, :home)
        # Creates the places, none named unless given.
        def initialize(folder: nil, variable: nil, sdks: [], home: Dir.home)
          super
        end
      end

      # The NDK's folder.
      attr_reader :root

      # The NDK in +places+' folder, or else the newest under
      # <tt>ndk/</tt> in one of its Android SDKs or the SDK Manager's
      # default folders. Raises Fledge::Error naming where it looked and
      # how to install one when there is none, or when the folder a
      # developer named has no toolchain for +host+.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   places = Fledge::MobileExtensions::NDK::Places.new(folder: "/opt/ndk", variable: "ANDROID_NDK_ROOT")
      #   Fledge::MobileExtensions::NDK.find(places, host: host).root # => "/opt/ndk"
      #--
      # SPDX-SnippetEnd
      #++
      def self.find(places, host:)
        folder = places.folder
        if folder
          ndk = new(folder, host:)
          return ndk if ndk.usable?

          raise Error, "#{places.variable} names #{folder}, which has no NDK toolchain for #{host}: #{ndk.bin} is missing."
        end
        looked = sdks(places, host)
        candidates = looked.flat_map { |sdk| Dir.glob(File.join(sdk, "ndk", "*")) }.select { |found| new(found, host:).usable? }
        newest = candidates.max_by { |found| Gem::Version.new(File.basename(found)[/\A[\d.]+/].to_s) }
        return new(newest, host:) if newest

        raise Error, "fledge needs the Android NDK to compile a gem's extension for Android, and found none. Install it " \
          "with Android Studio's SDK Manager or sdkmanager \"ndk;#{RECOMMENDED}\", and set ANDROID_NDK_ROOT to its folder " \
          "if it is not in an SDK that ANDROID_HOME names. It looked in #{VARIABLES.join(', ')} and in " \
          "#{looked.map { |sdk| File.join(sdk, 'ndk') }.join(', ')}."
      end

      # The Android SDKs +places+ names or the SDK Manager makes by default
      # on +host+.
      def self.sdks(places, host)
        defaults = [%w[Library Android sdk], %w[Android Sdk]]
        defaults << %w[AppData Local Android Sdk] if host.windows?
        [*places.sdks, *defaults.map { |folders| File.join(places.home, *folders) }].reject(&:empty?).uniq
      end
      private_class_method :sdks

      # Creates the NDK at +root+ for +host+, the Fledge::Platform of this
      # computer.
      def initialize(root, host:)
        @host = host
        @root = forward_slashes(root)
      end

      # The folder of the NDK's compilers and binutils for this computer.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   ndk.bin # => "/opt/ndk/toolchains/llvm/prebuilt/linux-x86_64/bin"
      #--
      # SPDX-SnippetEnd
      #++
      def bin
        File.join(@root, "toolchains", "llvm", "prebuilt", TAGS.fetch(@host.name, @host.name), "bin")
      end

      # The path of the NDK's tool +name+, such as <tt>llvm-ar</tt>.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   ndk.tool("llvm-ar") # => "/opt/ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-ar"
      #--
      # SPDX-SnippetEnd
      #++
      def tool(name)
        File.join(bin, @host.executable(name))
      end

      # The command that compiles as the NDK's +name+ does, such as
      # <tt>x86_64-linux-android34-clang++</tt>: that script, or on Windows,
      # where the NDK's scripts need a shell to run, clang itself, told
      # the script's target.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   ndk.compiler("x86_64-linux-android34-clang")
      #   # => "C:/ndk/toolchains/llvm/prebuilt/windows-x86_64/bin/clang.exe --target=x86_64-linux-android34"
      #--
      # SPDX-SnippetEnd
      #++
      def compiler(name)
        return File.join(bin, name) unless @host.windows?

        target, driver = name.split(/-(?=clang)/, 2)
        "#{tool(driver.to_s)} --target=#{target}"
      end

      # The folder of the NDK's libclang, which Windows' NDK keeps beside
      # clang.exe.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   ndk.libclang_folder # => "/opt/ndk/toolchains/llvm/prebuilt/linux-x86_64/lib"
      #--
      # SPDX-SnippetEnd
      #++
      def libclang_folder
        @host.windows? ? bin : File.join(File.dirname(bin), "lib")
      end

      # The NDK's sysroot, which holds Android's headers and libraries.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   ndk.sysroot # => "/opt/ndk/toolchains/llvm/prebuilt/linux-x86_64/sysroot"
      #--
      # SPDX-SnippetEnd
      #++
      def sysroot
        File.join(File.dirname(bin), "sysroot")
      end

      # The resource folder of the NDK's clang, which holds the headers it
      # brings itself (<tt>stdarg.h</tt> and the rest).
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   ndk.resource_dir # => "/opt/ndk/toolchains/llvm/prebuilt/linux-x86_64/lib/clang/21"
      #--
      # SPDX-SnippetEnd
      #++
      def resource_dir
        path = Command.run(tool("clang"), "-print-resource-dir", install: "Install the Android NDK again: #{@root} has no working clang.").strip
        forward_slashes(path)
      end

      # The ending of a program's file name on this computer.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   ndk.executable_extension # => ".exe"
      #--
      # SPDX-SnippetEnd
      #++
      def executable_extension
        @host.executable("")
      end

      # Makes +folder+, and in it +strip+, which is the NDK's
      # <tt>llvm-strip</tt>: a link to it, or on Windows a copy, since not
      # every account there may make a link.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   ndk.place_strip("work/android-tools")
      #--
      # SPDX-SnippetEnd
      #++
      def place_strip(folder)
        FileUtils.mkdir_p(folder)
        strip = File.join(folder, @host.executable("strip"))
        @host.windows? ? FileUtils.cp(tool("llvm-strip"), strip) : FileUtils.ln_sf(tool("llvm-strip"), strip)
      end

      # The folder of the NDK's own +make+, which only Windows' NDK brings
      # and only a Windows computer may lack, or +nil+.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   ndk.make_folder # => "C:/ndk/prebuilt/windows-x86_64/bin"
      #--
      # SPDX-SnippetEnd
      #++
      def make_folder
        File.join(@root, "prebuilt", TAGS.fetch(@host.name), "bin") if @host.windows?
      end

      # The CMake generator a build takes on this computer unless the
      # developer names one, or +nil+ for CMake's own choice: on Windows
      # that is Microsoft's tools, which can't build for Android, so it is
      # the Makefiles CMake writes elsewhere, which the NDK's +make+ runs.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   ndk.cmake_generator # => "Unix Makefiles"
      #--
      # SPDX-SnippetEnd
      #++
      def cmake_generator
        "Unix Makefiles" if @host.windows?
      end

      # Whether the NDK has a toolchain for this computer.
      def usable?
        File.directory?(bin)
      end

      # +path+ as the NDK's users take it: Windows takes either slash, and
      # make's shell and bindgen read a backslash as an escape.
      private def forward_slashes(path)
        @host.windows? ? path.tr("\\", "/") : path
      end
    end
  end
end
