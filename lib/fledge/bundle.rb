# frozen_string_literal: true

require "shellwords"
require_relative "error"
require_relative "evaluation"
require_relative "git_gem"
require_relative "locked_gem"
require_relative "bundle/gemspec_loads"
require_relative "bundle/groups"
require_relative "bundle/selection"
require_relative "bundle/sources"

module Fledge
  # What an app's Gemfile and Gemfile.lock say it ships, for each
  # platform.
  #
  # A developer runs a gem-shaped app as <tt>bundle exec exe/my_cool_app</tt>:
  # Bundler puts the project's own <tt>lib</tt> and every gem its
  # Gemfile.lock locks on the load path. A built app does the same, with
  # Bundler, so the app's code stays as it is. For that, each
  # target's runtime needs the very gems Bundler would choose on that
  # target, which a Gemfile.lock records for every platform it lists, as
  # <tt>bundle lock --add-platform</tt> and <tt>bundle cache
  # --all-platforms</tt> rely on.
  #
  # This class reads the Gemfile and its lockfile with Bundler itself,
  # refuses a lockfile the Gemfile has moved past (as Bundler refuses one
  # in frozen mode), and, for a platform, picks each gem the lockfile
  # locks for it as Bundler picks one at run time
  # (Bundler::MatchPlatform), in the default group, which is what
  # <tt>gem install</tt> gives a gem's program, and those Bundler's own
  # +with+ and +only+ settings ask for, less those its +without+ setting
  # leaves out, and leaving out gems the Gemfile limits to other
  # platforms. A gem from git comes at the
  # revision the lockfile locks (Fledge::GitGem). It refuses what it
  # cannot ship: a platform the lockfile does not lock, a git gem the
  # lockfile does not pin to a commit, a path gem outside the project
  # whose folder is not there, a gem without a checksum, and a Gemfile
  # that asks for another Ruby. It also reads the
  # build options Bundler would pass each gem's extension
  # (<tt>bundle config build.NAME</tt>).
  #
  # Use it in <tt>fledge build</tt> for an app with a Gemfile.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   bundle = Fledge::Bundle.new(Fledge::App.at("my_cool_app"))
  #   bundle.gems_for(Fledge::Platform.find("x64-mingw-ucrt"), ruby_version: "4.1.0.dev", patchlevel: "-1",
  #     bundler: "4.1.0.beta3", arch: "x64-mingw-ucrt").map(&:to_s)
  #   # => ["concurrent-ruby 1.3.8", "i18n 1.15.2", "sqlite3 2.10.2 (x64-mingw-ucrt)"]
  #--
  # SPDX-SnippetEnd
  #++
  class Bundle
    # Bundler's settings for the built app, in its .bundle/config, the
    # level of Bundler's settings that wins over every other
    # (Bundler::Settings#configs), which the launcher also has Bundler
    # read in place of the person's ~/.bundle/config. They are Warbler's
    # for a packed app (Warbler::Traits::Bundler, BUNDLE_CONFIG_DEFAULTS):
    # never switch to another Bundler (version: system), refuse a Gemfile
    # that has moved past its lockfile and never rewrite or touch the
    # lockfile (frozen), take the gems from Ruby's own gem folder, where
    # fledge build put them (path.system), and never install at boot
    # (auto_install). Fledge adds the groups the app leaves out
    # (+without+) and those it asks for (+with+), as Bundler's own
    # settings of those names (Groups#settings).
    SETTINGS = <<~YAML
      ---
      BUNDLE_VERSION: "system"
      BUNDLE_FROZEN: "true"
      BUNDLE_PATH__SYSTEM: "true"
      BUNDLE_AUTO_INSTALL: "false"
    YAML

    # The setting a phone's app adds to SETTINGS: Bundler's own
    # <tt>force_ruby_platform</tt>, which it documents as "Ignore the
    # current machine's platform and install only <tt>ruby</tt> platform
    # gems" (<tt>lib/bundler/man/bundle-config.1.ronn</tt>, at Bundler
    # 4.0.20), so that an iOS Ruby, which reports <tt>arm64-darwin</tt>,
    # never resolves a macOS gem.
    FORCE_RUBY_PLATFORM = "BUNDLE_FORCE_RUBY_PLATFORM: \"true\"\n"

    # Where Bundler finds a path gem's gemspecs (Bundler::Source::Path,
    # DEFAULT_GLOB).
    GEMSPECS = "{,*,*/*}.gemspec"

    # The Bundlers that compare a Gemfile's patch level with the running
    # Ruby's: every one before 4.1 (Bundler::RubyVersion#diff,
    # <tt>bundler/ruby_version.rb</tt>, lines 99 and 100, at Bundler
    # 4.0.22), and none from 4.1.0.beta1 on (lines 91 to 100 there).
    PATCHLEVEL_BUNDLERS = Gem::Requirement.new("< 4.1.0.a")

    # What #check_ruby adds when such a Bundler refuses the patch level -1
    # it gave a Gemfile whose first version is a prerelease
    # (Bundler::RubyVersion#initialize).
    PRERELEASE_FIRST = " Bundler before 4.1 asks for patch level -1 when the first version a Gemfile's ruby names is a prerelease; " \
      "name a release first, as in ruby \"< 4.2\", \">= 4.1.0.a\"."

    # Reads +app+'s Gemfile and lockfile. Raises Fledge::Error when there
    # is no lockfile, when Bundler cannot read either, or when the
    # lockfile is out of date. +gemspec_loads+, given a project gemspec's
    # path and the Gemfile's, answers the files evaluating it after the
    # Gemfile requires and loads (GemspecLoads, which starts a Ruby to
    # see). +computer+ is the Gem::Platform that <tt>fledge bundle</tt>
    # runs on, for which a message gives its commands.
    def initialize(app, gemspec_loads: GemspecLoads.new, computer: Gem::Platform.local)
      require "bundler"
      @app = app
      gemfile = File.join(app.root, app.gemfile.to_s)
      @lockfile = (File.basename(gemfile) == "gems.rb") ? File.join(app.root, "gems.locked") : "#{gemfile}.lock"
      unless File.file?(@lockfile)
        raise Error, "#{gemfile} has no lockfile at #{@lockfile}. Run fledge bundle lock, then build again."
      end

      @build_args = {} # : Hash[String, Array[String]]
      @reached = [] # : Array[Bundler::LazySpecification]
      @lacking = [] # : Array[Symbol]
      @shipped_lockfile = nil # : String?
      @gemfile = gemfile
      @gemspec_loads = gemspec_loads
      @computer = computer
      @definition, @groups = read(gemfile)
      @checksums = Bundle.checksums(File.read(@lockfile))
    end

    # The options Bundler would pass +name+'s extension when it compiles
    # it, from <tt>bundle config build.NAME</tt> at any level Bundler
    # reads (the project's <tt>.bundle/config</tt>, BUNDLE_BUILD__NAME,
    # or the developer's own), split as a shell would, as
    # Bundler::GemInstaller#spec_settings splits them.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # bundle config build.nokogiri --use-system-libraries
    #   bundle.build_args("nokogiri") # => ["--use-system-libraries"]
    #--
    # SPDX-SnippetEnd
    #++
    def build_args(name)
      @build_args.fetch(name, [])
    end

    # The path of the lockfile. A message gives it, since the Gemfile that
    # <tt>bundle exec fledge</tt> runs with can be another project's.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   bundle.lockfile # => "/path/to/project/Gemfile.lock"
    #--
    # SPDX-SnippetEnd
    #++
    attr_reader :lockfile

    private def read(gemfile)
      Evaluation.at_project(gemfile) do
        dsl = Bundler::Dsl.new
        Evaluation.to_stderr { dsl.eval_gemfile(gemfile) }
        # Frozen as the built app is, whatever the environment says: Bundler
        # adds the computer's own platform to a definition it may rewrite
        # (Bundler::Definition#initialize), and that platform is no more
        # locked for the app than the lockfile says.
        definition = Bundler.settings.temporary(frozen: true) do
          Evaluation.to_stderr { dsl.to_definition(Pathname.new(@lockfile), {}) }.tap { |read| read.ensure_equivalent_gemfile_and_lockfile(true) }
        end
        @build_args = build_settings
        [definition, Groups.read(definition)]
      end
    rescue Bundler::BundlerError => e
      advice = "#{fledge_bundle_advice(e.message)}#{empty_checksum_advice(e.message)}"
      raise Error, "Bundler can't read #{gemfile} and #{@lockfile}:\n#{e.message.rstrip}#{advice}"
    end

    # For a message of Bundler's that says to run a +bundle+ command, which
    # a developer with no Ruby has only through fledge.
    private def fledge_bundle_advice(message)
      message.include?("`bundle ") ? "\nWithout Bundler of your own, run that command as fledge bundle." : ""
    end

    # What has Bundler write the empty CHECKSUMS entry its +message+
    # names, if it names one. Bundler's own advice, to run bundle install
    # elsewhere, doesn't say how: it writes a checksum as it installs a
    # build (Bundler::Source::Rubygems#install at Bundler 4.1.4), and
    # <tt>bundle lock --add-checksums</tt> takes one from a gem server
    # that lists it (Bundler::Definition#add_checksums). An entry for this
    # computer's build comes before another's, since installing here fills
    # it.
    private def empty_checksum_advice(message)
      name = message[/empty CHECKSUMS entry for "([^"]+)"/, 1] or return ""
      entries = Bundle.checksum_section(File.read(@lockfile)).scan(/^  #{Regexp.escape(name)} \(([^)]+)\)$/).flatten
      platforms = entries.map { |entry| entry.to_s.split("-", 2)[1] || Gem::Platform::RUBY }
      here = platforms.any? { |platform| platform == Gem::Platform::RUBY || Gem::Platform.new(platform) === @computer }
      other = platforms.first unless here
      other ? other_platform_advice(name, other) : this_platform_advice(name, source: platforms.include?(Gem::Platform::RUBY))
    end

    # +source+ says that the entry of the gem's source build is empty,
    # which installing fills only when Bundler picks that build.
    private def this_platform_advice(name, source:)
      advice = "\nTo have Bundler write it, run this in #{File.dirname(@lockfile)}, then build again:\n  #{install_command(@computer)}"
      advice = "#{advice}#{source_build_advice(name)}" if source
      return advice if Dir.glob(File.join(File.dirname(@lockfile), "vendor", "cache", "#{name}-*.gem")).any?

      "#{advice}\n#{no_gem_file_advice(name)}"
    end

    private def source_build_advice(name)
      "\nIf this message comes back and #{name} is locked in a compiled build too, Bundler installs that one here: when each gem in " \
        "the lockfile has a source build, run this instead:\n  #{install_command(@computer, 'BUNDLE_FORCE_RUBY_PLATFORM')}"
    end

    private def other_platform_advice(name, platform)
      "\nThis computer doesn't install #{name}'s build for #{platform}. To have Bundler write its checksum, run this in the project " \
        "on a computer for #{platform}:\n  #{install_command(Gem::Platform.new(platform))}\nor, when a gem server lists the " \
        "checksum, run:\n  fledge bundle lock --add-checksums\nor, when the app isn't built for #{platform}, run this, naming each " \
        "platform under PLATFORMS in the lockfile that takes that build:\n  fledge bundle lock --remove-platform " \
        "#{Shellwords.escape(platform)}\nThen build again."
    end

    # The command that installs, on +computer+, each locked gem again, as
    # its shell takes it, with +variables+ set, and compiles nothing, so
    # that a gem with an extension needs no compiler.
    private def install_command(computer, *variables)
      command = "fledge bundle install --redownload"
      variables << "BUNDLE_NO_BUILD_EXTENSION"
      return "#{variables.map { |name| "$env:#{name} = 1; " }.join}#{command}" if computer.os.to_s.start_with?("mingw", "mswin")

      "#{variables.map { |name| "#{name}=1 " }.join}#{command}"
    end

    private def no_gem_file_advice(name)
      "vendor/cache has no #{name} .gem file, so Bundler asks a gem server for it. When no server has it, put the file in " \
        "vendor/cache first. A version only the Ruby itself ships, as a default gem, is one no gem server holds, as a preview " \
        "Ruby's can be. Pin #{name} in the Gemfile to a released version (gem \"#{name}\", \"~> X.Y\", with the version a gem " \
        "server lists), run fledge bundle lock, then build again."
    end

    # Every build.NAME setting Bundler has, by NAME.
    private def build_settings
      settings = Bundler.settings
      settings.all.filter_map do |key|
        next unless key.start_with?("build.")

        [key.delete_prefix("build."), Shellwords.shellsplit(settings[key].to_s)]
      end.to_h
    end

    # The entries of the CHECKSUMS section of the lockfile +text+.
    def self.checksum_section(text) # :nodoc:
      text[/^CHECKSUMS\n((?:  .*\n)*)/, 1].to_s
    end

    # The SHA-256 of each gem in the lockfile's CHECKSUMS section, by the
    # name the section gives it, such as <tt>sqlite3 (2.10.2-arm64-darwin)</tt>.
    def self.checksums(text) # :nodoc:
      checksum_section(text).scan(/^  (\S+ \([^)]+\)) sha256=([0-9a-f]{64})\b/).to_h { |name, sha256| [name.to_s, sha256.to_s] }
    end

    # What a build says of the Gemfile's groups the app leaves out: one
    # line that names those holding a gem the app doesn't get, when the
    # last #gems_for found any, and none otherwise.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   bundle.notes # => ["Leaving out the gem group development. If the app needs it, ..."]
    #--
    # SPDX-SnippetEnd
    #++
    def notes
      [@groups.note(@lacking)].compact
    end

    # The gems from a gem server or from git that +platform+'s app ships:
    # each gem the lockfile locks for +platform+ that the app's
    # dependencies reach, leaving out Bundler, the project's own gems,
    # the groups the app leaves out (Groups), and gems the Gemfile limits
    # to other platforms.
    # +ruby_version+ is the runtime's Ruby, for a dependency limited to
    # some Ruby versions, +patchlevel+ its RbConfig's PATCHLEVEL, and
    # +bundler+ the version of the Bundler the app runs
    # (Fledge::AppGems#bundler, or the runtime's own), which judge the
    # Gemfile's +ruby+ as the app's Bundler will at its start; +arch+ is
    # the runtime's architecture (RbConfig's), whose
    # RubyGems platform is the one the built app's Bundler runs as, so a
    # lockfile platform and a gem's build fit +platform+ exactly when they
    # would fit there (Bundler::Definition#current_platform_locked? and
    # Gem::Platform#===): <tt>arm64-darwin</tt> and
    # <tt>arm64-darwin-23</tt> fit rv-ruby's <tt>arm64-darwin23</tt>, and
    # a gem's <tt>arm64-darwin-24</tt> build does not. A lockfile that
    # locks the Mac only under another Darwin version, such as
    # <tt>arm64-darwin-24</tt>, is taken as <tt>bundle exec</tt> on that
    # Ruby takes it, and #app_files then holds the lockfile with the
    # runtime's platform added, which the app's frozen Bundler needs. A
    # Fledge::MobilePlatform's app runs Bundler with
    # <tt>force_ruby_platform</tt>, as which the lockfile must lock +ruby+, and
    # each gem is its +ruby+ build. A gem from a gem server whose best build for
    # +platform+ has a +required_ruby_version+ that excludes +ruby_version+
    # gives way to its source build, as the built app's Bundler would choose it
    # (Fledge::Bundle::Selection): the block, given the Fledge::LockedGem
    # of a build, answers its +required_ruby_version+ (a
    # Gem::Requirement), which the lockfile does not record; without a
    # block every build admits every Ruby. Raises Fledge::Error, saying what to run, when
    # the lockfile does not lock +platform+, the Gemfile asks for another
    # Ruby, a git gem is not pinned to a commit, a path gem outside the
    # project has no folder there or a path that ends in <tt>.</tt> or
    # <tt>..</tt>, or a gem has no checksum.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   bundle.gems_for(Fledge::Platform.find("x86_64-linux"), ruby_version: "4.1.0.preview1", patchlevel: "-1",
    #     bundler: "4.1.0.beta2", arch: "x86_64-linux").last.platform
    #   # => "x86_64-linux-gnu"
    #--
    # SPDX-SnippetEnd
    #++
    def gems_for(platform, ruby_version:, patchlevel:, bundler:, arch:, &required_ruby)
      target = Gem::Platform.new(platform.force_ruby_platform? ? Gem::Platform::RUBY : arch)
      check_ruby(ruby_version, patchlevel, bundler, platform)
      check_locked(platform, target)
      runs = -> (spec) { runs?(spec, platform, Gem::Version.new(ruby_version), required_ruby) }
      # Bundler's settings (a mirror, a login) are read from the project's
      # own folder, so the sources ask for them there.
      Evaluation.at_project(@gemfile) do
        selection = Selection.new(@definition, lockfile:, platform:, ruby_version:, target:, groups: @groups.shipped, runs:)
        specs = selection.specs
        @lacking = selection.lacking(@groups.left_out, specs)
        @reached = specs
        specs.filter_map { |spec| sources.gem_for(spec, platform) }.sort_by(&:name)
      end
    end

    # Raises Fledge::Error when the lockfile alone shows that +platform+'s
    # app can't be built: it doesn't lock the platform, or a gem of the
    # app's groups has no build for it. It needs no runtime and no
    # download, so that a build for another platform is refused before it
    # starts one.
    def check_locks(platform)
      target = Gem::Platform.new(platform.name)
      check_locked(platform, target)
      Evaluation.at_project(@gemfile) do
        Selection.new(@definition, lockfile:, platform:, ruby_version: RUBY_VERSION, target:, groups: @groups.shipped,
          runs: -> (_) { true }).specs
      end
    end

    # The Bundler <tt>bundle exec</tt> would run the app with in place of
    # the runtime's own, whose version is +running+ (such as
    # <tt>"4.0.20"</tt>), as a Fledge::LockedGem, or +nil+ when it runs
    # the runtime's. That is the Bundler the lockfile's BUNDLED WITH names,
    # which <tt>bundle install</tt> installs and which Bundler then
    # switches to (Bundler::SelfManager), unless Bundler's +version+
    # setting is +system+ or names another, or it is a development build,
    # or the block, given that gem, answers a +required_ruby_version+ (a
    # Gem::Requirement) that excludes the runtime's Ruby,
    # +ruby_version+, in which case <tt>bundle install</tt> keeps the
    # Bundler that runs it. Raises Fledge::Error when the lockfile has no
    # checksum for it.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # Gemfile.lock: BUNDLED WITH 4.0.19
    #   bundle.bundler_for("4.1.0.beta2", ruby_version: "4.1.0").to_s # => "bundler 4.0.19"
    #--
    # SPDX-SnippetEnd
    #++
    def bundler_for(running, ruby_version:, &required_ruby)
      Evaluation.at_project(@gemfile) do
        version = switch_version(Gem::Version.new(running)) or next nil
        gem = sources.bundler(version.to_s)
        next gem unless required_ruby

        gem if required_ruby.call(gem).satisfied_by?(Gem::Version.new(ruby_version))
      end
    end

    #--
    # SPDX-SnippetBegin
    # SPDX-License-Identifier: MIT
    # SPDX-SnippetCopyrightText: 2010-2019 André Arko, 2009 Engine Yard
    # SPDX-SnippetComment: Bundler::SelfManager#find_restart_version,
    #   #needs_switching?, #released?, and #lockfile_version, adapted from
    #   bundler/self_manager.rb at Bundler 4.0.20 (lines 99 to 109, 163 to
    #   165, and 181 to 200), and Bundler::LockfileParser.bundled_with
    #   (bundler/lockfile_parser.rb, lines 88 to 96), with the runtime's
    #   Bundler as the running one.
    #++
    private def switch_version(running)
      configured = Bundler.settings[:version]
      return nil if configured == "system"

      text = File.read(@lockfile)
      return nil unless text.include?("BUNDLED WITH")

      locked = Gem::Version.new(text.split("BUNDLED WITH").last.to_s.strip)
      version = (configured == "lockfile") ? locked : Gem::Version.new(configured)
      version unless version.to_s.end_with?(".dev") || version == running
    rescue ArgumentError
      nil
    end
    #--
    # SPDX-SnippetEnd
    #++

    # Whether +spec+'s build admits the runtime's Ruby, +version+, as
    # +required_ruby+ answers for a gem from a gem server (the only source
    # that locks more than one build of a gem).
    private def runs?(spec, platform, version, required_ruby)
      return true unless required_ruby && spec.source.is_a?(Bundler::Source::Rubygems)

      gem = sources.gem_for(spec, platform)
      !gem.is_a?(LockedGem) || required_ruby.call(gem).satisfied_by?(version)
    end

    # Refuses a Gemfile whose +ruby+ the runtime's Ruby, +ruby_version+ as
    # RubyGems reports it (Fledge::RuntimeContents#ruby_version) at
    # +patchlevel+, does not satisfy, as the app's Bundler, version
    # +bundler+, would refuse it at every start
    # (Bundler::Definition#validate_ruby!). The Bundler that runs
    # <tt>fledge build</tt> answers for the version; the patch level is
    # judged as +bundler+ judges it (#patchlevel_refused?).
    private def check_ruby(ruby_version, patchlevel, bundler, platform)
      wanted = @definition.ruby_version or return
      problem = wanted.diff(Bundler::RubyVersion.new([ruby_version], patchlevel, "ruby", ruby_version))&.first
      wants = "#{@gemfile} asks for Ruby #{wanted.versions.join(', ')}"
      raise Error, "#{wants}, and Fledge's runtime for #{platform} is Ruby #{ruby_version}." unless [nil, :patchlevel].include?(problem)
      return unless patchlevel_refused?(wanted.patchlevel, patchlevel, bundler)

      advice = (wanted.patchlevel == "-1") ? PRERELEASE_FIRST : ""
      raise Error, "#{wants} at patch level #{wanted.patchlevel}, and Fledge's runtime for #{platform} is Ruby #{ruby_version} " \
        "at patch level #{patchlevel}, which the app's Bundler, #{bundler}, refuses.#{advice}"
    end

    #--
    # SPDX-SnippetBegin
    # SPDX-License-Identifier: MIT
    # SPDX-SnippetCopyrightText: 2010-2019 André Arko, 2009 Engine Yard
    # SPDX-SnippetComment: Bundler::RubyVersion#diff's patch level clause
    #   and #matches?, adapted from bundler/ruby_version.rb at Bundler
    #   4.0.22 (lines 99 to 100 and 126 to 133), with the runtime's patch
    #   level as the running Ruby's, for the Bundler +bundler+.
    #++
    private def patchlevel_refused?(wanted, patchlevel, bundler)
      return false unless wanted && PATCHLEVEL_BUNDLERS.satisfied_by?(Gem::Version.new(bundler))
      return true unless wanted.is_a?(String)
      return wanted != patchlevel if wanted == "-1" || patchlevel == "-1"

      !Gem::Requirement.create(wanted).satisfied_by?(Gem::Version.create(patchlevel))
    end
    #--
    # SPDX-SnippetEnd
    #++

    #--
    # SPDX-SnippetBegin
    # SPDX-License-Identifier: MIT
    # SPDX-SnippetCopyrightText: 2010-2019 André Arko, 2009 Engine Yard
    # SPDX-SnippetComment: Bundler::Definition#validate_platforms! and
    #   #current_platform_locked?, adapted from bundler/definition.rb at
    #   Bundler 4.0.20 (lines 524 to 530 and 832 to 836), with the
    #   runtime's platform as Bundler's local one.
    #++
    private def check_locked(platform, target)
      @shipped_lockfile = nil
      locked = @definition.platforms
      return if locked.any? { |candidate| candidate.to_s == "ruby" || Gem::Platform.generic(target) == candidate || target === candidate }
      #--
      # SPDX-SnippetEnd
      #++
      return @shipped_lockfile = lockfile_with(target) if locked.any? { |candidate| other_darwin?(candidate, target) }

      raise Error, "#{@lockfile} locks no gems for #{platform}. Run fledge bundle lock --add-platform #{platform.lockfile_names.first}, " \
        "then build again."
    end

    # Whether +candidate+, a lockfile's platform, is +target+'s macOS
    # under another Darwin version, as <tt>arm64-darwin-24</tt> is to
    # <tt>arm64-darwin23</tt>: the same platform to Gem::Platform#===
    # but for the version, which it compares exactly. A phone's +target+
    # is +ruby+, which Gem::Platform.new gives as a String.
    private def other_darwin?(candidate, target)
      return false unless target.is_a?(Gem::Platform) && candidate.is_a?(Gem::Platform)

      target.os == "darwin" && candidate.os == "darwin" && !candidate.version.nil? &&
        (Gem::Platform.new("#{candidate.cpu}-darwin") === target) == true
    end

    # The lockfile as <tt>bundle exec</tt> on the runtime's Ruby writes it
    # when the lockfile locks no platform that Ruby's matches: with that
    # Ruby's platform, +target+, added to its platforms
    # (Bundler::Definition#add_current_platform, which a Bundler that is
    # not frozen calls, and Bundler::Runtime#setup, which then writes the
    # lockfile), and the rest as it was, since the gems it locks resolve
    # as before. The app's Bundler, frozen, refuses the developer's own
    # lockfile (Bundler::Definition#validate_platforms!) and takes this.
    private def lockfile_with(target)
      Evaluation.at_project(@gemfile) do
        dsl = Bundler::Dsl.new
        Evaluation.to_stderr { dsl.eval_gemfile(@gemfile) }
        Bundler.settings.temporary(frozen: true) do
          Evaluation.to_stderr { dsl.to_definition(Pathname.new(@lockfile), {}) }.tap { |definition| definition.add_platform(target) }.to_lock
        end
      end
    end

    # What the built app's +app+ folder holds in place of the project's
    # own files, by path relative to it: Bundler's settings for the app
    # (SETTINGS, as <tt>.bundle/config</tt>, with FORCE_RUBY_PLATFORM when
    # +force_ruby_platform+ is true, for a phone), the lockfile with the
    # runtime's platform added when the last #gems_for found it locks the
    # Mac only under another Darwin version, and each gemspec of the
    # project's own gems, evaluated now, as Bundler caches a git gem's
    # gemspecs evaluated so that one that runs git keeps working without
    # it (Bundler::Source::Git#serialize_gemspecs_in), and led by a line
    # that loads each of the project's files its evaluation after the
    # Gemfile required or loaded, such as
    # <tt>lib/my_cool_app/version.rb</tt>, which the app's Bundler then
    # loads at every start, as Bundler does under <tt>bundle exec</tt>.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   bundle.app_files.keys # => [".bundle/config", "my_cool_app.gemspec"]
    #--
    # SPDX-SnippetEnd
    #++
    def app_files(force_ruby_platform: false)
      settings = "#{SETTINGS}#{@groups.settings}#{FORCE_RUBY_PLATFORM if force_ruby_platform}"
      gemspecs = own_folders.flat_map { |folder| Dir.glob(GEMSPECS, base: folder).map { |name| File.join(folder, name) } }
      shipped = { ".bundle/config" => settings }
      lockfile = @shipped_lockfile
      shipped[@lockfile.delete_prefix("#{@app.root}/")] = lockfile if lockfile
      gemspecs.uniq.sort.each_with_object(shipped) do |path, files|
        spec = Evaluation.to_stderr { Bundler.load_gemspec(path) } or next
        spec.installed_by_version = Gem::VERSION
        files[path.delete_prefix("#{@app.root}/")] = with_loads(spec.to_ruby, path)
      end
    end

    # The evaluated gemspec +ruby+ of the gemspec at +path+, led by a line
    # that loads each file in the project that evaluating it after the
    # Gemfile loads, as it loads it. Under <tt>bundle exec</tt> Bundler
    # evaluates the Gemfile and then the gemspec at every start, so what
    # the gemspec requires or loads (<tt>bundle gem</tt>'s
    # <tt>lib/NAME/version.rb</tt>, and the constant it defines) is
    # loaded before the program's first line; the app's Bundler evaluates
    # the shipped Gemfile and gemspec at every start too, and loads the
    # same files, by the same paths, with no git. Which files those are,
    # the gemspec loads collaborator says (GemspecLoads, by default),
    # which raises Fledge::Error when it cannot evaluate them.
    private def with_loads(ruby, path)
      folder = File.dirname(File.realpath(path))
      root = "#{File.realpath(@app.root)}/"
      loads = @gemspec_loads.call(path, gemfile: @gemfile).filter_map do |kind, file|
        real = File.realpath(file)
        load_line(kind, relative(real, folder)) if real.start_with?(root)
      end.join
      loads.empty? ? ruby : ruby.sub(/^Gem::Specification\.new/) { "#{loads}\n#{Regexp.last_match(0)}" }
    end

    # The line of a shipped gemspec that loads the file at +path+, from
    # its folder, as the evaluation it replays did: a require_relative of
    # a file it required, and a Kernel#load of one it loaded, which a
    # require_relative would load only once.
    private def load_line(kind, path)
      return "load File.expand_path(#{path.inspect}, __dir__)\n" if kind == "load"

      "require_relative #{path.delete_suffix('.rb').inspect}\n"
    end

    # +path+ relative to +folder+.
    private def relative(path, folder)
      Pathname.new(path).relative_path_from(Pathname.new(folder)).to_s
    end

    # The gem named +name+ that the lockfile takes from a folder in the
    # project, as a Fledge::PathGem, or +nil+ when it takes none from
    # there, or when the app does not get it: the last #gems_for did not
    # reach it, as for a gem in a group the app leaves out. Its files ship with the project's, so #gems_for leaves it out
    # unless Fledge has something to build or write for it. Ask after
    # #gems_for.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   bundle.project_gem("greeter").app_path # => "gems/greeter"
    #--
    # SPDX-SnippetEnd
    #++
    def project_gem(name)
      spec = @definition.locked_gems.specs.find { |locked| locked.name == name }
      sources.project_gem(spec) if spec && @reached.any? { |reached| reached.name == name }
    end

    # The gems that the lockfile takes from a folder in the project and
    # the last #gems_for reached, each a Fledge::PathGem, whether #gems_for
    # returned it or left it out because its files ship with the project's
    # and Fledge has nothing to build or write for it. Ask after #gems_for.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   bundle.project_gems.map(&:app_path) # => ["gems/greeter", "."]
    #--
    # SPDX-SnippetEnd
    #++
    def project_gems
      @reached.filter_map { |spec| project_gem(spec.name) }.uniq
    end

    # The names of the gems that depend on the gem +name+, of those the
    # last #gems_for reached: the project's own gem among them, when a
    # gemspec line has it in the Gemfile. Ask after #gems_for.
    def dependents(name)
      @reached.select { |spec| spec.dependencies.any? { |dependency| dependency.name == name } }.map(&:name)
    end

    private def own_folders
      @definition.locked_gems.specs.filter_map { |spec| sources.own_folder(spec) }.uniq
    end

    private def sources
      @sources ||= Sources.new(root: @app.root, lockfile:, checksums: @checksums)
    end
  end
end
