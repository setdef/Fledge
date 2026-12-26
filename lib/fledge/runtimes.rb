# frozen_string_literal: true

require_relative "archive"
require_relative "error"
require_relative "runtime_join"
require_relative "version"
require_relative "runtimes/folder"
require_relative "runtimes/joined"
require_relative "runtimes/release"
require_relative "runtimes/tested_rubies"
require_relative "runtimes/chosen_rubies"

module Fledge
  # Finds the runtime archive for each platform you build for.
  #
  # A runtime is a launcher and a relocatable Ruby that Fledge's CI built
  # and tested (ADR 113). You should not need to build a Ruby, or own the
  # toolchain that builds one, to ship an app, so <tt>fledge build</tt>
  # does not build runtimes itself. It fetches a runtime's two parts and
  # joins them (Fledge::RuntimeJoin): the kit, which holds what Fledge adds
  # to Outfit's ruby and is published with this version's GitHub Release,
  # and the archive of Outfit's ruby that the kit says it was tested with,
  # published with Outfit's.
  #
  # When the environment variable +FLEDGE_RUNTIME_DIR+ names a folder, the
  # two parts come from there and nowhere else, each under the name its
  # release gives it: copies, for a build with no network, or parts CI or a
  # contributor just built. Otherwise they come from the cache
  # (<tt>$XDG_CACHE_HOME/fledge/runtimes</tt>, or
  # <tt>~/.cache/fledge/runtimes</tt>), and what it lacks is downloaded into
  # it. When +FLEDGE_RUNTIME_MIRROR+ names a base URL, both parts are
  # downloaded from there instead, as <tt>MIRROR/vVERSION/NAME</tt>, and
  # from nowhere else: a mirror that lacks a file fails the build rather
  # than quietly taking it from GitHub.
  #
  # Wherever it comes from, a kit must have the SHA-256 that the
  # +SHA256SUMS+ of this version's release lists for it, and Outfit's
  # archive the one the kit gives. The release publishes the kits of the
  # runtimes a CI run tested for its commit, or for the commit before it
  # when its own only writes the version it releases, so a pair that matches
  # is one that run tested. This class reads that file from GitHub, never
  # from a mirror, the first time it needs it, and keeps it in the cache, so
  # that a later build with both parts cached needs no network. Only in
  # +FLEDGE_RUNTIME_DIR+ may a kit go unchecked, while
  # +FLEDGE_RUNTIME_DIR_UNCHECKED+ is set, as it is for runtimes Fledge's
  # own CI and contributors build from a checkout, whose version may have no
  # release; the log says so. Outfit's archive is checked even then.
  #
  # A finder made with +opt_in+ finds each platform's opt-in runtime
  # (ADR 111), published beside the default one under a name of its own,
  # and never the default runtime in its place, whose Ruby may differ.
  #
  # A finder made with a +chosen+ release of Outfit's joins this version's
  # kits with that release's rubies in place of the ones they were tested
  # with. Outfit's archive must then have the SHA-256 that its release's
  # SUMS lists, which this class reads from GitHub as it does Fledge's.
  # A folder and a mirror have the archive in a subfolder named for the
  # release, as in <tt>outfit-rb/builds/v1.0.2</tt>.
  #
  # Use it to get the archive Fledge::Assembly copies an app into.
  #
  # === Examples
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   runtimes = Fledge::Runtimes.new
  #   runtimes.archive(Fledge::Platform.find("x86_64-linux"))
  #   # => "/home/you/.cache/fledge/runtimes/KIT_SHA256/fledge-runtime-0.0.0-x86_64-linux.tar.gz"
  #
  #   runtimes = Fledge::Runtimes.new(folder: "tmp/runtime")
  #   runtimes.archive(Fledge::Platform.find("arm64-darwin"))
  #   # => "/home/you/.cache/fledge/runtimes/KIT_SHA256/fledge-runtime-0.0.0-arm64-darwin.tar.gz"
  #--
  # SPDX-SnippetEnd
  #++
  class Runtimes
    # Where Fledge's GitHub Releases keep their assets.
    RELEASES = "https://github.com/setdef/Fledge/releases/download"

    # The extension of every runtime archive. Runtimes are .tar.gz on
    # every platform, Windows too, whatever a built app ships in: Fledge
    # reads them, not the person who runs the app.
    EXTENSION = Archive::TAR_GZ

    # Where a person reads Fledge's releases.
    RELEASES_PAGE = "https://github.com/setdef/Fledge/releases"

    # The file of a release that lists the SHA-256 of each of its other
    # files, as +sha256sum+ writes it.
    SUMS = "SHA256SUMS"

    # A line of SUMS: a SHA-256, and a file's name after two spaces, or a
    # space and an asterisk.
    SUM = /\A(?<sha256>\h{64}) [ *](?<name>.+)\z/

    # The file name of the runtime archive for +platform+ at +version+
    # (default: this Fledge's version): the platform's opt-in runtime
    # with +opt_in+, and its default runtime without.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.file_name(Fledge::Platform.find("x86_64-linux"), version: "0.1.0")
    #   # => "fledge-runtime-0.1.0-x86_64-linux.tar.gz"
    #   Fledge::Runtimes.file_name(Fledge::Platform.find("x86_64-linux"), version: "0.1.0", opt_in: true)
    #   # => "fledge-runtime-0.1.0-x86_64-linux-optin.tar.gz"
    #--
    # SPDX-SnippetEnd
    #++
    def self.file_name(platform, version: VERSION, opt_in: false)
      "fledge-runtime-#{version}-#{platform}#{'-optin' if opt_in}#{EXTENSION}"
    end

    # The file name of the kit of the runtime for +platform+ at +version+,
    # named as .file_name names the runtime itself: what Fledge adds to
    # Outfit's ruby in it, which Fledge::RuntimeJoin joins with that ruby.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.kit_name(Fledge::Platform.find("x86_64-linux"), version: "0.1.0")
    #   # => "fledge-kit-0.1.0-x86_64-linux.tar.gz"
    #--
    # SPDX-SnippetEnd
    #++
    def self.kit_name(platform, version: VERSION, opt_in: false)
      "fledge-kit-#{version}-#{platform}#{'-optin' if opt_in}#{EXTENSION}"
    end

    # The file name, in the release of +version+, of the makensis that runs
    # on +computer+, a Mac's or a Linux computer's Fledge::Platform: NSIS's
    # compiler, which makes a Windows app's setup program. Linux has one for
    # each processor, which links musl statically, so it runs with any C
    # library.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.makensis_name(Fledge::Platform.find("x86_64-linux"), version: "0.1.0")
    #   # => "fledge-makensis-0.1.0-x86_64-linux-musl.tar.gz"
    #--
    # SPDX-SnippetEnd
    #++
    def self.makensis_name(computer, version: VERSION)
      build = (computer.os == "linux") ? "#{computer.cpu}-linux-musl" : computer
      "fledge-makensis-#{version}-#{build}#{EXTENSION}"
    end

    # Creates the finder.
    #
    # [folder] A folder to take the parts of runtimes from, and nowhere
    #          else, or +nil+ (the default).
    # [unchecked] Whether to use a kit from +folder+ without checking it
    #             (default: +false+).
    # [mirror] A server that holds copies of the kits and of Outfit's
    #          archives, to download them from, or +nil+ (the default).
    # [cache_home] The folder of every program's cache, which holds
    #              Fledge's (default: <tt>.cache</tt> in your home folder).
    # [env] The environment to read a download's proxy from, as
    #       Fledge::Download does (default: +ENV+).
    # [releases] Where Fledge's releases keep their assets, which the
    #            release's SUMS always downloads from, and a kit when no
    #            mirror is set (default: RELEASES).
    # [log] Where to say that a download is starting or trying again, or
    #       +nil+.
    # [sums] The path of a SUMS file to check kits against in place of
    #        the release's, or +nil+ for the release's (the default).
    # [waits] The seconds to wait before each try again of a download
    #         that failed for a moment (default: Download::WAITS).
    # [opt_in] Whether to find each platform's opt-in runtime in place
    #            of its default one (default: +false+).
    # [chosen] The Fledge::ChosenRuby whose rubies to build on, or +nil+
    #          for the ones this version was tested with (the default).
    def initialize(folder: nil, unchecked: false, mirror: nil, cache_home: nil, releases: RELEASES, log: nil, sums: nil, waits: Download::WAITS, opt_in: false, env: ENV,
      chosen: nil
    )
      @chosen = chosen
      @env = env
      @folder = folder.to_s
      @unchecked = unchecked
      @mirror = mirror.to_s
      @cache_home = cache_home.to_s
      @opt_in = opt_in
      @releases = releases
      @log = log
      @sums = sums
      @waits = waits
      @archives = {} # : Hash[String, String]
      @kits = {} # : Hash[String, RuntimeJoin::Kit]
    end

    # A finder like this one, that finds each platform's opt-in runtime
    # with +opt_in+, and its default one without, on the rubies of the
    # release +chosen+, when there is one: for an app whose runtime is
    # known only once it is read, as Fledge::BuiltApp reads one.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.new.with(opt_in: true).at_hand(Fledge::Platform.find("x86_64-linux"))
    #   # => "/home/you/.cache/fledge/runtimes/KIT_SHA256/fledge-runtime-0.1.0-x86_64-linux-optin.tar.gz"
    #--
    # SPDX-SnippetEnd
    #++
    def with(opt_in:, chosen: nil)
      self.class.new(folder: @folder, unchecked: @unchecked, mirror: @mirror, cache_home: @cache_home, releases: @releases, log: @log, sums: @sums,
        waits: @waits, opt_in:, env: @env, chosen:)
    end

    # The oldest Linux that apps run on when they are built on the runtime
    # this finds for +platform+ (Fledge::Platform#linux_floor): +nil+ for
    # a platform that is not Linux.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.new(opt_in: true).linux_floor(Fledge::Platform.find("aarch64-linux")).glibc # => "2.28"
    #--
    # SPDX-SnippetEnd
    #++
    def linux_floor(platform)
      platform.linux_floor(opt_in: @opt_in)
    end

    # The path of the runtime archive for +platform+: its kit and the
    # archive of Outfit's ruby that the kit was tested with, or that was
    # chosen, joined into the cache, downloading each first if it is not
    # there. Raises Fledge::Error when either cannot be found, downloaded, or
    # checked, or when no app may be built on the chosen ruby.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.new.archive(Fledge::Platform.local)
    #--
    # SPDX-SnippetEnd
    #++
    def archive(platform)
      @archives[platform.to_s] ||= begin
        kit = kit(platform)
        join(platform, kit, rubies.archive(kit, platform))
      end
    end

    # Which archive of Outfit's holds the ruby of the runtime #archive gives
    # for +platform+: a Fledge::RuntimeJoin::Ruby. Raises Fledge::Error when
    # the chosen release has none that this version's kit can run.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.new.ruby(Fledge::Platform.local).name # => "ruby-4.1.0.macos.tar.gz"
    #--
    # SPDX-SnippetEnd
    #++
    def ruby(platform)
      rubies.ruby(kit(platform), platform)
    end

    # The release of Outfit's that was chosen, a Fledge::RubyChoice, when
    # its ruby for +platform+ is another than the one that this version's kit
    # was tested with, or +nil+.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.new.choice(Fledge::Platform.local) # => nil
    #--
    # SPDX-SnippetEnd
    #++
    def choice(platform)
      chosen = @chosen or return
      chosen.choice unless ruby(platform) == kit(platform).ruby
    end

    # Raises Fledge::Error when the chosen release has no ruby for
    # +computer+, the one that builds, on whose Ruby the gems of an app for
    # +platform+ compile.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.new.check_computer(Fledge::Platform.local, Fledge::MobilePlatform.find("android")) # => nil
    #--
    # SPDX-SnippetEnd
    #++
    def check_computer(computer, platform)
      ruby(computer) if @chosen
      nil
    rescue Error => e
      raise Error, "#{e.message}\nThis computer is #{computer}, and gems for #{platform} compile on its Ruby, of the same release."
    end

    # The kit of the runtime #archive gives for +platform+, which says which
    # archive of Outfit's it was tested with.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.new.kit(Fledge::Platform.local).name # => "ruby-4.1.0.macos.tar.gz"
    #--
    # SPDX-SnippetEnd
    #++
    def kit(platform)
      @kits[platform.to_s] ||= RuntimeJoin::Kit.read(@folder.empty? ? released_kit(platform) : folder.kit(kit_name(platform), file_name(platform)))
    end

    # The path of the file at +url+, whose SHA-256 is +sha256+: a program
    # a build needs beyond its runtime, which +note+ describes to a person.
    # It comes from where a runtime's parts do, FLEDGE_RUNTIME_DIR under its
    # name in +url+, or the cache, downloading it first from the mirror
    # (<tt>MIRROR/vVERSION/NAME</tt>) or from +url+. Raises Fledge::Error
    # when it cannot be found, downloaded, or checked.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.new.tool("https://example.com/tool-1.0.tar.gz", sha256: "9e3944ad...", note: "tool 1.0 (2.0 MB)")
    #   # => "/home/you/.cache/fledge/runtimes/tools/9e3944ad.../tool-1.0.tar.gz"
    #--
    # SPDX-SnippetEnd
    #++
    def tool(url, sha256:, note:)
      source.tool(url, sha256:, note:)
    end

    # The path of each of +files+, a Hash of what #tool takes. When they come
    # from FLEDGE_RUNTIME_DIR, the error names every one that is missing
    # there.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.new.tools([{ url: "https://example.com/part-1.0.tar.gz", sha256: "9e3944ad...", note: "a part of tool 1.0" }])
    #   # => ["/home/you/.cache/fledge/runtimes/tools/9e3944ad.../part-1.0.tar.gz"]
    #--
    # SPDX-SnippetEnd
    #++
    def tools(files)
      source.tools(files)
    end

    # The path of the file +name+ of this Fledge's release: a program a
    # build needs beyond its runtime, which +note+ describes to a person. It
    # comes from where a kit does, and is checked as one is. Raises
    # Fledge::Error when it cannot be found, downloaded, or checked.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.new.companion("fledge-makensis-0.1.0-arm64-darwin.tar.gz", note: "NSIS's compiler")
    #   # => "/home/you/.cache/fledge/runtimes/fledge-makensis-0.1.0-arm64-darwin.tar.gz"
    #--
    # SPDX-SnippetEnd
    #++
    def companion(name, note:)
      source.companion(name, note:)
    end

    # The path of the runtime archive for +platform+ when this computer has
    # both of its parts, and can check them, in FLEDGE_RUNTIME_DIR or the
    # cache, or +nil+. Downloads nothing, not even the release's SUMS:
    # <tt>fledge build --from</tt> needs nothing but the app it builds
    # from, and takes from a runtime at hand only what no app holds yet.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.new(cache_home: "/nowhere").at_hand(Fledge::Platform.local) # => nil
    #--
    # SPDX-SnippetEnd
    #++
    def at_hand(platform)
      path = source.kit_at_hand(kit_name(platform)) or return
      kit = RuntimeJoin::Kit.read(path)
      found = rubies.at_hand(kit, platform)
      join(platform, kit, found) if found
    end

    # The folder downloaded kits are kept in, with Outfit's archives in
    # <tt>outfit/SHA256</tt>, other programs in <tt>tools/SHA256</tt>, the SUMS of each release in a folder named for
    # its tag, and each joined runtime in a folder named for its kit's
    # SHA-256.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.new(cache_home: "/home/you/.cache").cache
    #   # => "/home/you/.cache/fledge/runtimes"
    #--
    # SPDX-SnippetEnd
    #++
    def cache
      base = @cache_home.empty? ? File.join(Dir.home, ".cache") : @cache_home
      File.join(File.expand_path(base), "fledge", "runtimes")
    end

    # The name of the runtime archive this finder takes for +platform+.
    private def file_name(platform)
      self.class.file_name(platform, opt_in: @opt_in)
    end

    private def kit_name(platform)
      self.class.kit_name(platform, opt_in: @opt_in)
    end

    # Where the parts of a runtime come from.
    private def source
      @folder.empty? ? release : folder
    end

    private def folder
      @parts_folder ||= Folder.new(@folder, unchecked: @unchecked, release:, log: @log)
    end

    private def release
      @release ||= Release.new(releases: @releases, mirror: @mirror, cache:, sums: @sums, waits: @waits, log: @log, env: @env)
    end

    # Which rubies the kits are joined with.
    private def rubies
      @rubies ||= if (chosen = @chosen)
        ChosenRubies.new(chosen, source:, sums: release.sums_of(chosen.url, chosen.choice.folder), opt_in: @opt_in)
      else
        TestedRubies.new(source)
      end
    end

    # The runtime of +kit+ and the ruby that +found+ is.
    private def join(platform, kit, found)
      Joined.new(cache, log: @log).call(platform, kit:, found:, name: file_name(platform)) { |stage| rubies.check(kit, platform, stage) }
    end

    private def released_kit(platform)
      name = kit_name(platform)
      sha256 = release.sum(name) or
        raise Error, "The v#{VERSION} release's #{SUMS} lists no #{name}, so Fledge #{VERSION} has no #{lacking(platform)}."
      release.kit(name, sha256)
    end

    # What a release that lists none of this finder's kits for +platform+
    # lacks.
    private def lacking(platform)
      return "runtime for #{platform} to download" unless @opt_in

      "opt-in runtime for #{platform} to download, and builds on no other runtime in its place. " \
        "To build on its default runtime, take accept-additional-license-obligations out of fledge.kdl"
    end
  end
end
