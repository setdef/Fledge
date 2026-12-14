# frozen_string_literal: true

require_relative "archive"
require_relative "error"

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
  #   Fledge::Platform.names # => ["arm64-darwin", "x86_64-linux", "aarch64-linux", "x64-mingw-ucrt"]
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
  class Platform < Data.define(:name)
    # The names of the platforms Fledge has runtimes for, in the order
    # it lists them.
    NAMES = %w[arm64-darwin x86_64-linux aarch64-linux x64-mingw-ucrt aarch64-mingw-ucrt].freeze

    # The oldest macOS an arm64-darwin app runs on: the launcher and
    # bin/ruby are built for it, a Mac app's Info.plist names it, and no
    # file in the runtime may need a newer one (the build of Ruby sets it).
    MACOS_MINIMUM = "26.0"

    # The oldest glibc a Linux runtime runs on: manylinux_2_28's, the
    # image Fledge's own compiled parts are built in, as low as a
    # maintained upstream gives it. A
    # runtime's build fails if any of its files needs a newer one. An app
    # whose gems need a newer one needs that (Fledge::Deb).
    GLIBC_MINIMUM = "2.28"

    # The newest libstdc++ symbol versions every Linux with glibc 2.28
    # has, by family: GLIBCXX_3.4.24 and CXXABI_1.3.11, the newest that
    # auditwheel 6.4.2's <tt>manylinux-policy.json</tt> allows a
    # manylinux_2_28 wheel, which is the policy Linkage::SYSTEM_LIBRARIES
    # follows. openEuler 20.03's libstdc++ 7.3.0 has no newer, though
    # Debian 10's 8.3.0 and AlmaLinux 8's 8.5.0 have GLIBCXX_3.4.25.
    # A compiled file that needs a newer one may not load there
    # (Fledge::NativeBuild::Floors).
    LIBSTDCXX_MINIMUM = { "GLIBCXX" => "3.4.24", "CXXABI" => "1.3.11" }.freeze

    # The operating systems (#os) whose platforms have an opt-in runtime
    # (ADR 111). It is the one list of them: a build on a platform of any
    # other system builds a project that opts in on the platform's default
    # runtime, and a platform's opt-in runtime is built and published only
    # where this says it has one.
    OPT_IN_SYSTEMS = %w[linux windows].freeze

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

      raise UsageError, "'#{name}' is not a platform Fledge has runtimes for. Platforms: #{NAMES.join(', ')}."
    end

    # The platform of the computer described by +gem_platform+ (default:
    # this one). Raises Fledge::Error when Fledge has no runtime for it.
    #
    # RubyGems names a Mac with its Darwin version and a Linux computer
    # with its C library, when that is not glibc. A target needs neither:
    # one macOS runtime serves every supported version, and only glibc
    # Linux has runtimes, so a Linux with musl, named <tt>x86_64-linux-musl</tt>,
    # has none. RubyInstaller's Ruby names Windows exactly as
    # the target is named, +x64-mingw-ucrt+.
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

    # Whether the platform has an opt-in runtime (ADR 111), as its #os is
    # one of OPT_IN_SYSTEMS.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.find("x86_64-linux").opt_in_runtime?  # => true
    #   Fledge::Platform.find("arm64-darwin").opt_in_runtime?  # => false
    #--
    # SPDX-SnippetEnd
    #++
    def opt_in_runtime?
      OPT_IN_SYSTEMS.include?(os)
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

    # The oldest macOS the platform's apps run on (MACOS_MINIMUM), or
    # +nil+ for a platform that is not macOS.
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
      (os == "darwin") ? MACOS_MINIMUM : nil
    end

    # Which system's libraries an app's compiled gems may assume on the
    # platform (Fledge::Linkage): "windows-arm64" on ARM64 Windows, whose
    # System32 holds ARM64 DLLs, not x64's, and otherwise the platform's #os.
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
      return "windows-arm64" if name == "aarch64-mingw-ucrt"

      os
    end

    # The oldest glibc the platform's apps run on (GLIBC_MINIMUM), or +nil+
    # for a platform that is not Linux.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.find("x86_64-linux").glibc_minimum # => "2.28"
    #--
    # SPDX-SnippetEnd
    #++
    def glibc_minimum
      (os == "linux") ? GLIBC_MINIMUM : nil
    end

    # The newest libstdc++ symbol version of each family (GLIBCXX,
    # CXXABI) that every Linux the platform's apps run on has
    # (LIBSTDCXX_MINIMUM), or +nil+ for a platform that is not Linux.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Platform.find("x86_64-linux").libstdcxx_minimum # => { "GLIBCXX" => "3.4.24", "CXXABI" => "1.3.11" }
    #--
    # SPDX-SnippetEnd
    #++
    def libstdcxx_minimum
      (os == "linux") ? LIBSTDCXX_MINIMUM : nil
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
