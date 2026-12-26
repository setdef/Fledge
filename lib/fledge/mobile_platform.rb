# frozen_string_literal: true

require_relative "disk"
require_relative "error"
require_relative "platform"

module Fledge
  # A phone's system Fledge builds an app's project for: +ios+, for
  # iPhones and iPads, or +android+.
  #
  # A desktop app is built for the computer <tt>fledge build</tt> runs on. A
  # phone builds nothing, so its app is built on a computer whose tools build
  # for it, from a project that Fledge writes: Xcode, which runs only on macOS, for iOS; and the Android SDK's
  # Gradle plugin, which Google supports on macOS, Windows, and x86-64 Linux,
  # for Android, as Briefcase, Flutter, React Native, and Tauri build them. Each
  # mobile runtime is one archive for two targets, named for the system, and no
  # gem publishes a build for any of them, so each of an app's gems is its
  # +ruby+ build, which Bundler picks, as it would on any computer it resolved
  # no build for, with <tt>force_ruby_platform</tt>.
  #
  # This class names the two, says on which computers each's project is written
  # and its app built, and
  # answers what Fledge::Bundle and Fledge::AppGems ask of a target.
  #
  # Use it for <tt>fledge ios project</tt> and <tt>fledge android project</tt>.
  #
  # === Examples
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   ios = Fledge::MobilePlatform.find("ios")
  #   ios.to_s                    # => "ios"
  #   ios.lockfile_names          # => ["ruby"]
  #   ios.check_build_host(Fledge::Platform.find("x86_64-linux"))
  #   # raises Fledge::Error: An iOS app is built with Xcode, ...
  #--
  # SPDX-SnippetEnd
  #++
  class MobilePlatform < Data.define(:name)
    ##
    # :attr_reader: name
    # The system's name, as <tt>fledge build</tt> takes it and as its
    # runtime archive is named: <tt>"ios"</tt> or <tt>"android"</tt>.

    # The computers each system's app is built on, from its project, by the
    # platform names of Fledge::Platform.
    HOSTS = {
      "ios" => %w[arm64-darwin],
      "android" => %w[arm64-darwin x86_64-linux x64-mingw-ucrt],
    }.freeze

    # The computers each system's project is written on. Writing an iOS
    # project doesn't run a tool of Apple's, so it is written on any computer
    # Fledge has a runtime for; an Android project's gems compile with the
    # NDK, where Gradle then builds it.
    PROJECT_HOSTS = { "ios" => Platform::NAMES, "android" => HOSTS.fetch("android") }.freeze

    # What a person calls each system.
    TITLES = { "ios" => "An iOS app", "android" => "An Android app" }.freeze

    # Why each system's app is built only on HOSTS.
    WHY = {
      "ios" => "with Xcode, which runs only on macOS",
      "android" => "with the Android SDK, which Google supports on macOS, Windows, and x86-64 Linux",
    }.freeze

    # The platform each system's Ruby reports for its extensions' folders
    # (<tt>Gem::Platform.local</tt> there), which RubyGems and Bundler
    # name a built gem's extension folder by: iOS's two slices report the
    # same, and Android's one tree serves both ABIs.
    GEM_PLATFORMS = {
      "ios" => %w[arm64-darwin],
      "android" => %w[aarch64-linux-android x86_64-linux-android],
    }.freeze

    # The names of the systems Fledge builds apps' projects for.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobilePlatform.names # => ["ios", "android"]
    #--
    # SPDX-SnippetEnd
    #++
    def self.names
      HOSTS.keys
    end

    # The system named +name+, or +nil+ for any other name.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobilePlatform.find("android").name # => "android"
    #   Fledge::MobilePlatform.find("arm64-darwin") # => nil
    #--
    # SPDX-SnippetEnd
    #++
    def self.find(name)
      new(name:) if HOSTS.key?(name)
    end

    # The command that writes this system's project, as a person types it:
    # <tt>fledge ios project</tt> or <tt>fledge android project</tt>.
    def project_command
      "fledge #{name} project"
    end

    # Raises Fledge::Error unless this system's project is written on the
    # computer whose Fledge::Platform is +host+.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobilePlatform.find("android").check_host(Fledge::Platform.find("x86_64-linux")) # => nil
    #--
    # SPDX-SnippetEnd
    #++
    def check_host(host)
      check(host, PROJECT_HOSTS.fetch(name))
    end

    # Raises Fledge::Error unless this system's app is built, and run, on
    # the computer whose Fledge::Platform is +host+.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobilePlatform.find("ios").check_build_host(Fledge::Platform.find("x86_64-linux"))
    #   # raises Fledge::Error: An iOS app is built with Xcode, ...
    #--
    # SPDX-SnippetEnd
    #++
    def check_build_host(host)
      check(host, HOSTS.fetch(name))
    end

    # What to do with the project written into +folder+ for the app named
    # +app+, on the computer whose Fledge::Platform is +host+, when that
    # computer can't build it and the next step is another computer's, or
    # +nil+.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobilePlatform.find("ios").next_step(Fledge::Platform.find("x86_64-linux"), folder: "dist/Hello-ios", app: "Hello")
    #   # => "To build the app, copy dist/Hello-ios to a Mac, and open Hello.xcodeproj there in Xcode."
    #--
    # SPDX-SnippetEnd
    #++
    def next_step(host, folder:, app:)
      return unless name == "ios" && !HOSTS.fetch(name).include?(host.name)

      "To build the app, copy #{folder} to a Mac, and open #{app}.xcodeproj there in Xcode."
    end

    # The Fledge::Disk that says which of the app's files are links, on the
    # computer whose Fledge::Platform is +host+: git, for an iOS app written
    # on Windows, which keeps no link as a Mac does, so that the app Xcode
    # builds there has the links of one written on a Mac; and otherwise the
    # disk.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobilePlatform.find("ios").disk(Fledge::Platform.find("x64-mingw-ucrt")) # => #<Fledge::Disk::FromGit>
    #--
    # SPDX-SnippetEnd
    #++
    def disk(host)
      (name == "ios" && host.windows?) ? Disk::FromGit.new : Disk.new
    end

    private def check(host, hosts)
      return if hosts.include?(host.name)

      raise Error, "#{TITLES.fetch(name)} is built #{WHY.fetch(name)}, and this computer is #{host}. " \
        "Build it on #{hosts.join(', ')}."
    end

    # The platforms of the phone's Ruby, by which RubyGems and Bundler
    # keep a gem's built extensions.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobilePlatform.find("ios").gem_platforms # => ["arm64-darwin"]
    #--
    # SPDX-SnippetEnd
    #++
    def gem_platforms
      GEM_PLATFORMS.fetch(name)
    end

    # Never: a phone is not Windows. Fledge::Bundle asks, for a Gemfile's
    # <tt>platforms:</tt>.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobilePlatform.find("ios").windows? # => false
    #--
    # SPDX-SnippetEnd
    #++
    def windows?
      false
    end

    # The names a Gemfile.lock's PLATFORMS section gives this system: only
    # +ruby+, since the app's Bundler resolves its lockfile with
    # <tt>force_ruby_platform</tt>, as on a computer no gem has a build
    # for.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobilePlatform.find("android").lockfile_names # => ["ruby"]
    #--
    # SPDX-SnippetEnd
    #++
    def lockfile_names
      [Gem::Platform::RUBY]
    end

    # Whether the app's Bundler takes only +ruby+ gems: always, on a
    # phone.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobilePlatform.find("ios").force_ruby_platform? # => true
    #--
    # SPDX-SnippetEnd
    #++
    def force_ruby_platform?
      true
    end

    # A phone's app needs no macOS, as Platform#macos_required answers for
    # an app on a desktop.
    def macos_required
      nil
    end

    # The system's name.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   "Hello-#{Fledge::MobilePlatform.find('ios')}" # => "Hello-ios"
    #--
    # SPDX-SnippetEnd
    #++
    def to_s
      name
    end
  end
end
