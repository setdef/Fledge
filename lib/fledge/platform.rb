# frozen_string_literal: true

require_relative "archive"
require_relative "error"
require_relative "linux_floor"

module Fledge
  # A platform Fledge builds apps for, named as RubyGems names it.
  #
  # You already meet RubyGems' platform names in a Gemfile.lock and in
  # precompiled gems: +arm64-darwin+, +x86_64-linux+. The same names say
  # which precompiled gem fits a runtime, so Fledge names its targets
  # with them. But RubyGems also knows platforms
  # Fledge has no runtime for, and names the computer you are on in more
  # detail (<tt>arm64-darwin-25</tt>) than a target needs.
  #
  # This class holds the platforms Fledge has runtimes for, finds one by
  # name, maps the computer you are on to one, and knows what differs
  # between them: the archive a built app ships in (a .zip on Windows,
  # where a person double-clicks one, and a .tar.gz elsewhere, which
  # keeps executable bits and symlinks) and the name of its executable.
  #
  # Use it to name the computer a build is for, and the runtime it uses.
  #
  # === Examples
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   Fledge::Platform.find("x86_64-linux").name # => "x86_64-linux"
  #   Fledge::Platform.names # => ["arm64-darwin", "x86_64-linux", "aarch64-linux", "x86_64-linux-musl", "aarch64-linux-musl", "x64-mingw-ucrt", "aarch64-mingw-ucrt"]
  #
  #   # On an Apple Silicon Mac:
  #   Fledge::Platform.local.name # => "arm64-darwin"
  #
  #   Fledge::Platform.find("x86_64-linux").archive_extension # => ".tar.gz"
  #   Fledge::Platform.find("x64-mingw-ucrt").archive_extension # => ".zip"
  #   Fledge::Platform.find("x64-mingw-ucrt").executable("hello") # => "hello.exe"
  #--
  # SPDX-SnippetEnd
  #++
  class Platform < Data.define(:name, :macos_required)
    def initialize(name:, macos_required: nil) # :nodoc:
      super
    end

    # Whether +other+ is the platform of the same name, whichever macOS an
    # app needs on either (#needing_macos).
    def ==(other)
      case other
      when Platform then name == other.name
      else false
      end
    end

    # As #==, so that a platform finds itself in a Hash.
    alias_method :eql?, :==

    # The same for every platform that is #== to this one.
    def hash
      name.hash
    end

    # The names of the platforms Fledge has runtimes for, in the order
    # it lists them.
    NAMES = %w[arm64-darwin x86_64-linux aarch64-linux x86_64-linux-musl aarch64-linux-musl x64-mingw-ucrt aarch64-mingw-ucrt].freeze

    # The oldest macOS an arm64-darwin app runs on: the launcher and
    # bin/ruby are built for it, a Mac app's Info.plist names it, and no
    # file in the runtime may need a newer one (the build of Ruby sets it).
    MACOS_MINIMUM = "26.0"

    # The oldest Windows that an app runs on: Windows 11, version 21H2, build
    # 22000, its original release (Microsoft Learn, "Windows 11 release
    # information"), because Fledge supports Windows 11 and later.
    WINDOWS_MINIMUM = "10.0.22000.0"

    # The platform a person who writes another word for one most likely
    # means.
    LIKELY = {
      "windows" => "x64-mingw-ucrt",
      "win" => "x64-mingw-ucrt",
      "mingw" => "x64-mingw-ucrt",
      "macos" => "arm64-darwin",
      "mac" => "arm64-darwin",
      "darwin" => "arm64-darwin",
      "osx" => "arm64-darwin",
      "linux" => "x86_64-linux",
      "musl" => "x86_64-linux-musl",
      "alpine" => "x86_64-linux-musl",
    }.freeze

    # The oldest musl that an app for Linux with musl runs on: the newest
    # that any file of a runtime calls for, which Outfit's musl rubies
    # set. Its symbols are listed in <tt>lib/fledge/musl-RELEASE.symbols</tt>.
    MUSL_MINIMUM = "1.2.5"

    # The floor (Fledge::LinuxFloor) of each Linux platform's runtimes, its
    # default one and its opt-in one (ADR 111). It is the one list of them:
    # the image a runtime's compiled parts are built in, the check of every
    # file of the runtime, the warnings about a gem's compiled files, the
    # glibc <tt>fledge.cfg</tt> and a <tt>.deb</tt> record, and the
    # documents follow it.
    #
    # A default runtime may hold no code under the LGPL without a linking
    # exception (ADR 111), and every program holds the start code of the
    # glibc it was linked against. In glibc 2.28 that code has the
    # exception for x86-64 and not for ARM64. In 2.39, the oldest after it
    # that a maintained image has, it has the exception for both.
    LINUX_FLOORS = {
      "x86_64-linux" => { default: LinuxFloor::MANYLINUX_2_28, optin: LinuxFloor::MANYLINUX_2_28 },
      "aarch64-linux" => { default: LinuxFloor::MANYLINUX_2_39, optin: LinuxFloor::MANYLINUX_2_28 },
    }.freeze

    ##
    # :attr_reader: name
    # The RubyGems platform name, such as <tt>"x86_64-linux"</tt>.

    # The names of every platform Fledge has runtimes for.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.names.first # => "arm64-darwin"
    #--
    # SPDX-SnippetEnd
    #++
    def self.names
      NAMES
    end

    # The platform named +name+. Raises Fledge::UsageError, listing the
    # platforms Fledge knows, for any other name.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.find("aarch64-linux") # => #<data Fledge::Platform name="aarch64-linux">
    #--
    # SPDX-SnippetEnd
    #++
    def self.find(name)
      return new(name:) if NAMES.include?(name)

      likely = LIKELY[name.downcase]
      suggestion = " Did you mean #{likely}?" if likely
      raise UsageError, "'#{name}' is not a platform Fledge has runtimes for.#{suggestion} Platforms: #{NAMES.join(', ')}."
    end

    # The platform of the computer described by +gem_platform+ (default:
    # this one). Raises Fledge::Error when Fledge has no runtime for it.
    #
    # RubyGems names a Mac with its Darwin version and a Linux computer
    # with its C library, when that is not glibc. A target names the C
    # library only for musl: one macOS runtime serves every supported
    # version, and a Linux with glibc, named <tt>x86_64-linux</tt> or
    # <tt>x86_64-linux-gnu</tt>, takes the glibc runtime. A Linux with
    # musl is <tt>x86_64-linux-musl</tt> or <tt>aarch64-linux-musl</tt>.
    # RubyInstaller's Ruby names Windows exactly as the target is named,
    # +x64-mingw-ucrt+.
    #
    # [gem_platform] A Gem::Platform (default: Gem::Platform.local).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.local(Gem::Platform.new("arm64-darwin-25")).name # => "arm64-darwin"
    #--
    # SPDX-SnippetEnd
    #++
    def self.local(gem_platform = Gem::Platform.local)
      name = target_name(gem_platform)
      return new(name:) if NAMES.include?(name)

      raise Error, "Fledge has no runtime for this computer's platform (#{gem_platform}). " \
        "Build on one it has: #{NAMES.join(', ')}."
    end

    private_class_method def self.target_name(gem_platform) # :nodoc:
      cpu = gem_platform.cpu
      os = gem_platform.os
      version = gem_platform.version
      return "#{cpu}-darwin" if os == "darwin"
      return "#{cpu}-linux" if os == "linux" && [nil, "gnu"].include?(version)

      gem_platform.to_s
    end

    # Whether the platform is Windows, whose apps are a .exe in a .zip.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.find("x64-mingw-ucrt").windows? # => true
    #--
    # SPDX-SnippetEnd
    #++
    def windows?
      name.end_with?("-mingw-ucrt")
    end

    # The operating system's name, as the libraries it provides are listed
    # under (Fledge::Linkage): +darwin+, +linux+, or +windows+.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.find("aarch64-linux").os # => "linux"
    #--
    # SPDX-SnippetEnd
    #++
    def os
      return "windows" if windows?

      name.end_with?("-darwin") ? "darwin" : "linux"
    end

    # The processor the platform's apps run on, as Fledge::Binary names
    # the processor a compiled file is for: +x86_64+ or +aarch64+, which
    # RubyGems calls +x64+ on Windows and +arm64+ on macOS.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.find("arm64-darwin").cpu # => "aarch64"
    #--
    # SPDX-SnippetEnd
    #++
    def cpu
      name.start_with?("x86_64-", "x64-") ? "x86_64" : "aarch64"
    end

    # The oldest macOS the platform's apps run on: MACOS_MINIMUM, or the
    # newer one an app needs (#needing_macos), and +nil+ for a platform
    # that is not macOS.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.find("arm64-darwin").macos_minimum # => "26.0"
    #--
    # SPDX-SnippetEnd
    #++
    def macos_minimum
      (os == "darwin") ? macos_required || MACOS_MINIMUM : nil
    end

    # This platform for an app that needs macOS +version+ or newer, as a
    # project's <tt>macos { minimum-version }</tt> says, which raises
    # #macos_minimum and sets #macos_required. It is this platform as it is
    # when +version+ is +nil+ or no newer than MACOS_MINIMUM, and on every
    # other system.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.find("arm64-darwin").needing_macos("27.0").macos_minimum # => "27.0"
    #--
    # SPDX-SnippetEnd
    #++
    def needing_macos(version)
      return self unless os == "darwin" && version && Gem::Version.new(version) > Gem::Version.new(MACOS_MINIMUM)

      with(macos_required: version.delete_suffix((version.count(".") == 2) ? ".0" : ""))
    end

    # Whether the platform is Linux with musl's C library in place of
    # glibc's, as Alpine is.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.find("x86_64-linux-musl").musl? # => true
    #   Fledge::Platform.find("x86_64-linux").musl?      # => false
    #--
    # SPDX-SnippetEnd
    #++
    def musl?
      name.end_with?("-linux-musl")
    end

    # Which system's libraries an app's compiled gems may assume on the
    # platform (Fledge::Linkage): "windows-arm64" on ARM64 Windows, whose
    # System32 holds ARM64 DLLs, not x64's; "linux-musl" on Linux with
    # musl, which has none of glibc's libraries; and otherwise the
    # platform's #os.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.find("aarch64-mingw-ucrt").libraries # => "windows-arm64"
    #--
    # SPDX-SnippetEnd
    #++
    def libraries
      return "linux-musl" if musl?
      return "windows-arm64" if name == "aarch64-mingw-ucrt"

      os
    end

    # The oldest Linux that apps on one of the platform's runtimes run on,
    # from LINUX_FLOORS, or +nil+ for a platform that is not Linux with
    # glibc.
    #
    # [opt_in] Whether the runtime is the opt-in one (ADR 111), and not the
    #          default one.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.find("x86_64-linux").linux_floor(opt_in: false).glibc # => "2.28"
    #   Fledge::Platform.find("arm64-darwin").linux_floor(opt_in: false)       # => nil
    #--
    # SPDX-SnippetEnd
    #++
    def linux_floor(opt_in:)
      LINUX_FLOORS.dig(name, opt_in ? :optin : :default)
    end

    # The names a Gemfile.lock's PLATFORMS section gives this platform,
    # any of which locks gems for it: the name itself, and on Linux its
    # glibc name too, which RubyGems treats as the same platform
    # (Gem::Platform#=== normalizes +gnu+ away). A macOS lockfile
    # platform with a Darwin version, such as <tt>arm64-darwin-25</tt>,
    # is not among them: it fits a runtime of another Darwin version only
    # through the lockfile Fledge::Bundle ships in its place.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.find("x86_64-linux").lockfile_names # => ["x86_64-linux", "x86_64-linux-gnu"]
    #   Fledge::Platform.find("arm64-darwin").lockfile_names # => ["arm64-darwin"]
    #--
    # SPDX-SnippetEnd
    #++
    def lockfile_names
      name.end_with?("-linux") ? [name, "#{name}-gnu"] : [name]
    end

    # Whether the app's Bundler takes only +ruby+ gems: never on a
    # desktop, whose gems' builds for it Bundler picks
    # (Fledge::MobilePlatform#force_ruby_platform?).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.find("x86_64-linux").force_ruby_platform? # => false
    #--
    # SPDX-SnippetEnd
    #++
    def force_ruby_platform?
      false
    end

    # The extension of the archive a built app ships in.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.find("arm64-darwin").archive_extension # => ".tar.gz"
    #--
    # SPDX-SnippetEnd
    #++
    def archive_extension
      windows? ? Archive::ZIP : Archive::TAR_GZ
    end

    # The file name an executable called +name+ has on this platform:
    # +name+ on macOS and Linux, and <tt>name.exe</tt> on Windows, which
    # runs only files named so.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.find("x86_64-linux").executable("hello")   # => "hello"
    #   Fledge::Platform.find("x64-mingw-ucrt").executable("hello") # => "hello.exe"
    #--
    # SPDX-SnippetEnd
    #++
    def executable(name)
      windows? ? "#{name}.exe" : name
    end

    # The path of Ruby in this platform's runtime, unpacked with its top
    # folder at +root+.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.find("x64-mingw-ucrt").runtime_ruby("runtime") # => "runtime/ruby/bin/ruby.exe"
    #--
    # SPDX-SnippetEnd
    #++
    def runtime_ruby(root)
      File.join(root, windows? ? "ruby/bin" : "bin", executable("ruby"))
    end

    # The platform's name.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   "hello-#{Fledge::Platform.find('x86_64-linux')}" # => "hello-x86_64-linux"
    #--
    # SPDX-SnippetEnd
    #++
    def to_s
      name
    end
  end
end
