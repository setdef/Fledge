# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "archive"
require_relative "cache_tag"
require_relative "default_contents"
require_relative "disk"
require_relative "desktop_entry"
require_relative "entry"
require_relative "error"
require_relative "install_scripts"
require_relative "installers"
require_relative "mac_bundle"
require_relative "native_build/floors"
require_relative "packages"
require_relative "platform"
require_relative "project_files"
require_relative "repeatable_tar_gz"
require_relative "signing"
require_relative "version"
require_relative "windows_resources"
require_relative "assembly/build_tools"
require_relative "assembly/fledge_tool"
require_relative "assembly/record"
require_relative "assembly/runtime_folder"

module Fledge
  # Puts one app into one platform's runtime: a folder and its archive.
  #
  # A runtime archive holds a launcher named +launcher+ (+launcher.exe+
  # on Windows, beside +launcherw.exe+ for windowed apps) beside the Ruby
  # it embeds. A built app is that runtime with the launcher renamed to
  # the app's name, the app's project copied into its +app+ folder, and a
  # CONFIG beside the launcher that tells it which program in +app+ to run
  # and, for a project with a Gemfile, which Gemfile to set up.
  # The app's identity goes in as each operating system reads it: on
  # Windows, into the program's own resources
  # (Fledge::WindowsResources); for a windowed app on macOS, as an
  # <tt>.app</tt> bundle that holds all of it (Fledge::MacBundle); for a
  # windowed app on Linux, as a desktop entry and icons beside the program
  # (Fledge::DesktopEntry). It is written twice: as
  # <tt>OUT/NAME-PLATFORM/</tt>, to try, and as
  # <tt>OUT/NAME-PLATFORM.tar.gz</tt> (<tt>.zip</tt> for Windows), to
  # ship; and a windowed app's installers (Fledge::Installers) are
  # written beside them, from the folder, with the installer files the
  # runtime keeps in its +tools+ folder, which no app holds unless its
  # <tt>fledge.kdl</tt> sets +build-tools+ (Assembly::BuildTools): then
  # the app carries them, after its code is signed, as the runtime has
  # them, for <tt>fledge build --from</tt>, and, before its code is
  # signed, Fledge itself to run it with (Assembly::FledgeTool).
  #
  # This class unpacks the runtime with tar (Fledge::Archive), moves it
  # into the folder, adds CONFIG, the app's project, and the files the
  # build adds (the app's gems), and places the launcher last, once
  # everything it must describe or seal is there, and signs what it signs;
  # then it writes the installers, has Apple notarize a macOS app when
  # the build notarizes (Fledge::Notary), so that the archive carries
  # the ticket stapled to its bundle, and writes the
  # folder's archive (Fledge::Archive.pack), as the platform names it
  # (Fledge::Platform#archive_extension), with the permissions and
  # symlinks the runtime was built with and those of what it added. It
  # refuses to let an added file replace one the runtime holds, replaces
  # a previous build of the same app and platform, and removes what it
  # wrote if the build fails.
  #
  # Use it once per target in <tt>fledge build</tt>.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   platform = Fledge::Platform.find("x86_64-linux")
  #   Fledge::Assembly.new(
  #     app: Fledge::App.at("examples/hello"),
  #     platform:,
  #     runtime: Fledge::Runtimes.new.archive(platform),
  #     out: File.expand_path("dist")
  #   ).call
  #   # => "/path/to/dist/Hello-x86_64-linux.tar.gz"
  #--
  # SPDX-SnippetEnd
  #++
  class Assembly
    # The launcher's name inside a runtime archive, before the platform
    # adds an extension.
    LAUNCHER = "launcher"

    # The windowed launcher's name inside a Windows runtime, before its
    # extension: a GUI-subsystem program, named as RubyInstaller names
    # +rubyw.exe+ beside +ruby.exe+.
    WINDOWED_LAUNCHER = "launcherw"

    # The runtime's folder of what fledge build runs or copies and no app
    # holds: the AppImage runtime in a Linux runtime, and NSIS in a
    # Windows one, which also holds llvm-readobj.
    TOOLS = "tools"

    # The file beside the launcher that says what it runs. The launcher
    # reads it as Python reads the pyvenv.cfg beside its interpreter (PEP
    # 405): lines of <tt>key = value</tt>.
    CONFIG = "fledge.cfg"

    # The start of the comment in CONFIG that names the app's main
    # program, whose file <tt>fledge build --from</tt> takes its launcher
    # from (Fledge::BuiltApp): a person may rename the app's folder, and
    # a <tt>.deb</tt> installs it under its identifier, so no folder's
    # name says it.
    MAIN_PROGRAM = "# Main program: "

    # The comment in CONFIG of an app built on its platform's opt-in
    # runtime (ADR 111), which <tt>fledge build --from</tt> reads
    # (Fledge::BuiltApp), so that an app built from it keeps that runtime.
    OPT_IN = "# Built on its platform's opt-in runtime."

    # The comment that an earlier Fledge wrote for OPT_IN, when it called
    # the opt-in runtime the copyleft runtime. <tt>fledge build --from</tt>
    # reads it as OPT_IN, so that an app built then counts as opted in.
    EARLIER_OPT_IN = "# Built on its platform's copyleft runtime."

    # The start of the comment in CONFIG of an app whose ruby is another
    # than the one its Fledge was tested with, which the release it is from
    # follows (Fledge::RubyChoice). <tt>fledge build --from</tt> reads it
    # (Fledge::BuiltApp), so that an app built from it says so too.
    CHOSEN = "# Built on a ruby that its project chose: "

    # Creates the assembly.
    #
    # [app] The Fledge::App to ship.
    # [platform] The Fledge::Platform the runtime is for.
    # [runtime] The path of the runtime archive.
    # [out] The folder builds go to, as an absolute path.
    # [app_files] Contents for files in the app's folder, by path relative
    #             to it, in place of the project's own file at that path or
    #             beside the rest.
    # [replacements] Contents for files of the project that ship, by path
    #                relative to it, in place of the project's own, which
    #                add no file (Fledge::AppGems#replacements).
    # [files] More entries for the built folder, with paths relative to
    #         it, which may not replace anything the runtime holds.
    # [signing] The signer (Fledge::Signing.for) that signs the app's code
    #           once everything is in it, and its installers, or +nil+
    #           for an unsigned build.
    # [from] The Fledge::BuiltApp whose runtime and gems the app takes in
    #        place of the runtime archive's (<tt>fledge build --from</tt>),
    #        or +nil+; +runtime+ is then that app's path.
    # [bundler] The version of the Bundler the app runs with in place of
    #           the runtime's own, which +files+ install
    #           (Fledge::AppGems#bundler), or +nil+ for the runtime's.
    # [visual_c_runtime] The DLLs of Microsoft's Visual C++ runtime the
    #                    gems need and the app does not carry, which the
    #                    launcher looks for in System32
    #                    (Fledge::AppGems#visual_c_runtime).
    # [log] Where warnings go, such as standard error, or +nil+ for
    #       nowhere.
    # [project] The Fledge::ProjectFiles the app gets its copy of the
    #           project from.
    # [needs] Files of the project the app needs, though git may ignore
    #         them (Fledge::AppGems#needs).
    # [fledge] The Fledge an app that sets +build-tools+ gets
    #          (Fledge::Assembly::FledgeTool).
    # [time] The time, in seconds since 1970, that the installers Fledge
    #        writes record (Installers.write).
    # [installers] Which of the app's installers to write
    #              (Installers.formats, CrossBuild#installers).
    # [cross] Whether the computer that builds is of another platform than
    #         the app's, so that a tool of the app's system that fails here
    #         doesn't fail the build (Fledge::Deb.write).
    # [makensis] The path of the makensis that writes a setup program on a
    #            computer that isn't Windows' (CrossBuild#makensis), or +nil+.
    # [seal] What signs a Mac bundle ad hoc when +signing+ is +nil+
    #        (Fledge::MacBundle#finish).
    # [ruby] The Fledge::RubyChoice of the release that the runtime's ruby
    #        is from, when it is another than the one this Fledge was tested
    #        with, or +nil+.
    def initialize(app:, platform:, runtime:, out:, app_files: {}, replacements: {}, files: [], signing: nil, from: nil, bundler: nil, visual_c_runtime: [],
      log: nil, project: ProjectFiles.new(app), needs: [], timestamped: false, time: RepeatableTarGz::TIME, fledge: FledgeTool.new, installers: Installers.formats(app, platform), cross: false, makensis: nil, disk: Disk.new,
      seal: MacBundle::Codesign, ruby: nil, project_keys: {}
    )
      @ruby = ruby
      @project_keys = project_keys
      @app = app
      @bundler = bundler
      @visual_c_runtime = visual_c_runtime
      @log = log
      @from = from
      @timestamped = timestamped
      @time = time
      @installers = installers
      @cross = cross
      @makensis = makensis
      @disk = disk
      @seal = seal
      @platform = platform
      @runtime = runtime
      @out = out
      @app_files = app_files
      @replacements = replacements
      @project = project
      @needs = needs
      @files = files
      @beside_archive = [] # : Array[String]
      @signing = signing
      @fledge = app.config.build_tools ? fledge : FledgeTool::Absent.new
    end

    # The paths of the files #call wrote beside the archive, from the
    # signed app, after it has run: the app's installers, such as
    # <tt>OUT/NAME-PLATFORM.dmg</tt>, its packages, and the scripts that
    # install it; empty for an app that has none.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   assembly.call
    #   assembly.beside_archive # => ["/path/to/dist/Hello Window-x86_64-linux.AppImage"]
    #--
    # SPDX-SnippetEnd
    #++
    attr_reader :beside_archive

    # The built app's folder and archive name: <tt>NAME-PLATFORM</tt>.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   assembly.base_name # => "Hello-x86_64-linux"
    #--
    # SPDX-SnippetEnd
    #++
    def base_name
      "#{@app.name}-#{@platform}"
    end

    # Writes the built app's folder and archive, and returns the
    # archive's path. Raises Fledge::Error when the runtime is not a
    # Fledge runtime, the app's name collides with a file in it, or an
    # added file would replace one of the runtime's.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   assembly.call # => "/path/to/dist/Hello-x86_64-linux.tar.gz"
    #--
    # SPDX-SnippetEnd
    #++
    def call
      @app.programs.each do |program|
        executable = @platform.executable(program.name)
        taken_names = { "app" => "its own app folder", CONFIG => "the file that says what it runs" }
        taken_names[TOOLS] = "the tools it carries" if @app.config.build_tools
        taken_names.each do |taken, what|
          raise Error, "an app named #{program.name} would collide with #{what}. Give it another name." if executable.casecmp?(taken)
        end
      end

      build
    end

    # The contents of CONFIG for the app: its entry point, and its
    # Gemfile when it has one, relative to the +app+ folder, the Bundler
    # it runs when that is not the runtime's own, and its identifier when
    # it has one, which the Windows launcher makes its AppUserModelID. Its first line, a comment the launcher skips, names
    # the Fledge release and the platform the app was built with, which
    # <tt>fledge build --from</tt> reads (Fledge::BuiltApp); on glibc
    # Linux a second comment names the glibc the app needs (#glibc),
    # which <tt>--from</tt> reads too, so that it need not read the
    # compiled files again with a tool its computer may lack.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   assembly.launch_config.lines.first
    #   # => "# Written by fledge build 0.5.0 for x86_64-linux: what this app's program runs.\n"
    #   assembly.launch_config.lines.drop(1)
    #   # => ["entry = exe/my_cool_app\n", "gemfile = Gemfile\n"]
    #--
    # SPDX-SnippetEnd
    #++
    def launch_config
      Assembly.launch_config(@app, system_libraries: @app.config.system_libraries(@platform.os),
        system_typelibs: @app.config.system_typelibs(@platform.os), visual_c_runtime: @visual_c_runtime,
        built: "#{VERSION} for #{@platform}", main: @app.main.name, bundler: @bundler, glibc:, opt_in: @app.config.opt_in_components?,
        macos_minimum: @platform.macos_required, ruby: @ruby)
    end

    # The glibc the app needs on glibc Linux, which its <tt>.deb</tt>
    # depends on, or +nil+ on another platform: the newest that any of
    # the files the build adds to the runtime needs, the project's and
    # the gems', and at least the runtime's floor, to which the runtime's
    # build holds its own files (NativeBuild::Floors.glibc). An app built
    # from another (+from+) has that app's gems, whose glibc it recorded
    # (BuiltApp#glibc), so only its new project's files are read: a
    # project with no compiled file needs no tool that reads them.
    private def glibc
      return @glibc if defined?(@glibc)

      from = @from
      floor = from ? from.glibc : @platform.linux_floor(opt_in: @app.config.opt_in_components?)&.glibc
      @glibc = NativeBuild::Floors.glibc([*app_entries, *(from ? [] : [*@files, *@fledge.files])], @platform, floor:)
    end

    # The contents of CONFIG for +app+ (#launch_config), which the
    # launcher reads, and on a phone the embedding API's
    # <tt>fledge_ruby_run_app</tt>, whose first line says it was
    # written by +writer+, the command a person typed, and, given +built+,
    # which release and for which platform, such as
    # <tt>0.5.0 for x86_64-linux</tt>. A phone's project says
    # <tt>fledge ios project</tt> or <tt>fledge android project</tt>,
    # which MobilePlatform#project_command answers. Given
    # +bundler+, a version, it names the Bundler the app's gems are set up
    # with, which the build installed in the runtime's gem folder, in place
    # of the runtime's own. Given +visual_c_runtime+, the DLLs of
    # Microsoft's Visual C++ runtime the gems need and the app does not
    # carry, the Windows launcher looks for each in System32 before Ruby
    # starts, as the Linux launcher looks for +system_libraries+, and then
    # has libgirepository load each of +system_typelibs+. Given +glibc+,
    # a version, its second line, a comment too, says the app needs that
    # glibc or a newer one: the launcher refuses a key it does not know,
    # and skips a comment, so an app's runtime need not know the line.
    # Given +opt_in+, a comment after those, OPT_IN, says the app was
    # built on its platform's opt-in runtime. Given +ruby+, a
    # Fledge::RubyChoice, another, CHOSEN, says which release its ruby is
    # from.
    # Raises
    # Fledge::Error for a program or Gemfile whose name the file cannot
    # hold.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Assembly.launch_config(Fledge::App.at("examples/hello")).lines.last
    #   # => "entry = main.rb\n"
    #--
    # SPDX-SnippetEnd
    #++
    #
    # An app of several programs keeps its Gemfile at the top
    # and gives each program a section headed by the program's name, which
    # the launcher matches with its own file name:
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   puts Fledge::Assembly.launch_config(Fledge::App.at("test/fixtures/programs")).lines.drop(1).join
    #   # [Shared Save]
    #   # entry = window.rb
    #   # identifier = com.setdef.fledge.SharedSave
    #   #
    #   # [shared-save]
    #   # entry = bin/shared-save
    #--
    # SPDX-SnippetEnd
    #++
    def self.launch_config(app, system_libraries: [], system_typelibs: [], visual_c_runtime: [], built: nil, writer: "fledge build", bundler: nil, glibc: nil,
      opt_in: false, main: nil, macos_minimum: nil, ruby: nil
    )
      by = built ? "#{writer} #{built}" : writer
      notes = [("#{MAIN_PROGRAM}#{main}" if main), ("# Needs glibc #{glibc} or newer, the newest any of its compiled files needs." if glibc), (OPT_IN if opt_in), ("#{CHOSEN}#{ruby}." if ruby)]
      needs = notes.compact.map { |note| "#{note}\n" }.join
      programs = app.programs
      shared = system_config(system_libraries, system_typelibs, visual_c_runtime, macos_minimum)
      return "# Written by #{by}: what this app's program runs.\n#{needs}#{single_config(app, shared, bundler)}" if programs.size == 1

      lines = [*bundle_config(app, bundler), *shared]
      lines << "" unless lines.empty?
      programs.each do |program|
        lines.push("[#{program.name}]", "entry = #{config_value(program.entry)}")
        identifier = program.identity.identifier
        lines << "identifier = #{identifier}" if identifier
        lines << ""
      end
      "# Written by #{by}: what this app's programs run.\n#{needs}#{lines.join("\n").chomp}\n"
    end

    private_class_method def self.single_config(app, shared, bundler) # :nodoc:
      lines = ["entry = #{config_value(app.entry)}", *bundle_config(app, bundler)]
      identifier = app.identity.identifier
      lines << "identifier = #{identifier}" if identifier
      "#{[*lines, *shared].join("\n")}\n"
    end

    # The lines that name the libraries the launcher looks for before
    # Ruby starts: +system_libraries+ and +system_typelibs+ from the Linux
    # distribution, and the Visual C++ runtime's DLLs,
    # +visual_c_runtime+, in System32.
    private_class_method def self.system_config(system_libraries, system_typelibs, visual_c_runtime, macos_minimum) # :nodoc:
      lines = [] # : Array[String]
      lines << "system_libraries = #{system_libraries.join(' ')}" unless system_libraries.empty?
      lines << "system_typelibs = #{system_typelibs.join(' ')}" unless system_typelibs.empty?
      lines << "visual_c_runtime = #{visual_c_runtime.join(' ')}" unless visual_c_runtime.empty?
      lines << "macos_minimum = #{macos_minimum}" if macos_minimum
      lines
    end

    # The lines that name +app+'s Gemfile, if it has one, and +bundler+.
    private_class_method def self.bundle_config(app, bundler) # :nodoc:
      gemfile = app.gemfile or return []

      lines = ["gemfile = #{config_value(gemfile)}"]
      lines << "bundler = #{bundler}" if bundler
      lines
    end

    private_class_method def self.config_value(path) # :nodoc:
      if path.match?(/[\r\n]/) || path != path.strip
        raise Error, "#{path.inspect} can't be an app's program or Gemfile: its name begins or ends with a space, or holds a line break"
      end

      path
    end

    # The entries of the built app's +app+ folder, with paths relative to
    # the folder that holds it: the folder, the entries
    # +project+ (Fledge::ProjectFiles#entries), with the contents +app_files+ gives in
    # place of a file's own, and then the files of +app_files+ the project
    # does not have; and the contents +replacements+ gives in place of a
    # file's own, for the files the project has alone.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Assembly.app_entries(Fledge::ProjectFiles.new(Fledge::App.at("examples/hello")).entries, {}).map(&:path)
    #   # => ["app", "app/fledge.kdl", "app/main.rb"]
    #--
    # SPDX-SnippetEnd
    #++
    def self.app_entries(project, app_files, replacements = {})
      remaining = app_files.dup
      entries = project.map do |entry|
        content = remaining.delete(entry.path) || replacements[entry.path]
        entry = entry.with(content:) if content && entry.type == :file
        entry.with(path: "app/#{entry.path}")
      end
      [Entry.directory("app"), *entries, *remaining.map { |path, content| Entry.file("app/#{path}", content) }]
    end

    private def build
      remove_output
      CacheTag.make_folder(@out)
      @record = Record.new(folder)
      Dir.mktmpdir(".fledge-build-", @out) do |work|
        runtime = runtime_folder(work)
        bundle = MacBundle.for(@app.identity, platform: @platform, folder:, project_keys: @project_keys)
        contents = bundle ? bundle.resources : folder
        @record.note(contents, runtime.move_into(contents))
        check_default(contents)
        File.binwrite(File.join(contents, CONFIG), launch_config)
        copy_app(contents)
        @files.each { |entry| add(contents, entry) }
        tools = runtime.tools
        add_fledge(contents, runtime)
        finish(bundle, runtime)
        add_build_tools(contents, runtime) if @app.config.build_tools
        check_default(contents)
        @beside_archive = write_beside_archive(tools, work)
        notarize(bundle)
        Archive.pack(folder, to: archive, known: @record.to_h)
      end
      archive
    rescue
      remove_output
      raise
    end

    # Refuses an app in +contents+ that holds what only a project that opts
    # in may get (DefaultContents): as soon as its runtime is in place, and
    # again once all of it is, before its archive, its installers, or its
    # packages are written from it.
    private def check_default(contents)
      DefaultContents.check(contents, opt_in: @app.config.opt_in_components?)
    end

    # Writes the installers and packages that hold the app, beside its
    # archive, from the folder as it is once everything in it is signed,
    # with the runtime's +tools+ and in the folder +work+, and the scripts
    # that install it, and returns their paths.
    private def write_beside_archive(tools, work)
      installers = Installers.write_all(@app, @platform, formats: @installers, folder:, tools:, signing: @signing, glibc:, timestamped: @timestamped, time: @time, known: @record.to_h, log: @log, cross: @cross, makensis: @makensis)
      [*installers, *packages.write(folder, work:, glibc:), *install_scripts.write(@out)]
    end

    # The runtime, unpacked into +work+: the archive's, or the runtime of
    # the app the build is from.
    private def runtime_folder(work)
      app_names = [@app.name, *@app.programs.map(&:name)].uniq
      from = @from
      from ? from.unpack(app_names:, work:) : RuntimeFolder.new(@runtime, platform: @platform, app_names:, work:, links: @disk.keeps_links?)
    end

    # Adds Fledge to the tools folder in +contents+, for an app that sets
    # build-tools, before anything is signed: it is code of the app's, so
    # the app's signature covers it.
    private def add_fledge(contents, runtime)
      entries = @fledge.entries(launcher: runtime.launcher(LAUNCHER), program: @platform.executable(FledgeTool::NAME))
      entries.each { |entry| add(contents, entry) }
    end

    private def add_build_tools(contents, runtime)
      tools = BuildTools.new(runtime, platform: @platform, opt_in: @app.config.opt_in_components?)
      @record.note(contents, tools.copy_into(contents))
    end

    # Places a copy of the runtime's launcher for +program+ in +into+:
    # on Windows with the program's resources in it
    # (Fledge::WindowsResources); on Linux, after a windowed program's
    # desktop entry.
    private def place_launcher(runtime, program, into: folder)
      path = File.join(into, @platform.executable(program.name))
      raise Error, "an app named #{program.name} would collide with the runtime's #{File.basename(path)}. Give it another name." if File.exist?(path) || File.symlink?(path)

      FileUtils.cp(runtime.launcher(launcher_name(program)), path, preserve: true)
      note_launcher(into, program.name, runtime, launcher_name(program))
      identity = program.identity
      WindowsResources.apply(path, identity:) if @platform.windows?
      desktop(identity) if @platform.os == "linux" && identity.windowed?
      path
    end

    # Notes that the launcher named +launcher+ is in +into+ as the program
    # +name+.
    private def note_launcher(into, name, runtime, launcher)
      @record.note(into, [runtime.launcher_entry(launcher).with(path: @platform.executable(name))])
    end

    # Writes the desktop entry and icons of the windowed Linux program
    # whose identity is +identity+, and names on the log each size of
    # Icon::LINUX its icon has no PNG for, since a desktop then scales
    # the nearest one.
    private def desktop(identity)
      DesktopEntry.new(identity).entries.each { |entry| add(folder, entry) }
      icon = identity.icon
      missing = icon ? icon.linux_missing : [] # : Array[Integer]
      return if missing.empty?

      files = missing.map { |size| "#{icon&.name}-#{size}.png" }
      @log&.puts "fledge build: warning: the icon has no #{files.join(', ')}, so Linux desktops scale the nearest size there is"
    end

    # Writes +entry+, whose path is relative to +root+, unless it is a
    # folder already there; any other entry already there is the
    # runtime's, which nothing the build adds may replace.
    private def add(root, entry)
      target = File.join(root, entry.path)
      return if entry.type == :directory && File.directory?(target)
      raise Error, "#{entry.path} is in #{@runtime} already, so the build can't add its own" if File.exist?(target) || File.symlink?(target)
      if entry.type == :symlink && @platform.windows?
        raise Error, "#{base_name}/#{entry.path} is a symbolic link, which a .zip for Windows cannot hold. Replace it with what it points to."
      end

      entry.write_into(root) unless entry.type == :symlink && !@disk.keeps_links?
      @record.note(root, [entry])
    end

    # Makes a copy of +runtime+'s launcher each of the app's programs,
    # last of all, and signs what the build signs: the bundle, which
    # seals the rest, or the app's folder.
    #
    # A bundle's program is the windowed one (App#main); a console program
    # beside it lives in the bundle's +MacOS+ folder, as a bundle's helper
    # tools do, linked from the app's folder.
    private def finish(bundle, runtime)
      unless bundle
        @app.programs.each { |program| place_launcher(runtime, program) }
        @signing&.sign_folder(folder)
        return
      end

      main = @app.main
      helpers = @app.programs.reject { |program| program == main }
      macos = bundle.executables
      FileUtils.mkdir_p(macos)
      helpers = helpers.map { |program| place_launcher(runtime, program, into: macos) }
      note_launcher(macos, main.name, runtime, LAUNCHER)
      @record.note(bundle.path, bundle.links)
      unwritten = @disk.keeps_links? ? {} : @record.links(File.join(bundle.path, "Contents")) # : Hash[String, String]
      bundle.finish(runtime.launcher(LAUNCHER), helpers:, signing: mac_signing, seal: @seal, unwritten:)
      helpers.each do |helper|
        name = File.basename(helper)
        add(folder, Entry.symlink(name, File.join(File.basename(bundle.path), "Contents", "MacOS", name)))
      end
    end

    # Has Apple notarize the signed app, when the build notarizes: after
    # its disk image is written and signed, which is what is sent when
    # there is one, and before the archive, which then carries the
    # bundle with its ticket stapled.
    private def notarize(bundle)
      image = @beside_archive.find { |path| path.end_with?(Installers::SUFFIX.fetch("dmg")) }
      mac_signing&.notary&.notarize(folder, bundle: bundle&.path, image:)
    end

    # The signer of a macOS app, when the build signs one.
    private def mac_signing
      signing = @signing
      signing if signing.is_a?(MacSigning)
    end

    # The runtime's launcher for +program+: the windowed one on Windows
    # for a windowed program, the one launcher elsewhere.
    private def launcher_name(program)
      (@platform.windows? && program.identity.windowed?) ? WINDOWED_LAUNCHER : LAUNCHER
    end

    private def packages
      @packages ||= Packages.for(@app, @platform, log: @log)
    end

    private def install_scripts
      @install_scripts ||= InstallScripts.for(@app, @platform)
    end

    private def folder
      File.join(@out, base_name)
    end

    private def archive
      "#{folder}#{@platform.archive_extension}"
    end

    private def remove_output
      FileUtils.rm_rf(folder)
      FileUtils.rm_f(archive)
      FileUtils.rm_f(Installers::SUFFIX.keys.map { |format| Installers.file_name(format, folder) })
      FileUtils.rm_f(packages.file_patterns.flat_map { |pattern| Dir.glob(pattern, base: @out) }.map { |name| File.join(@out, name) })
      FileUtils.rm_f(install_scripts.file_names.map { |name| File.join(@out, name) })
    end

    # The project's entries in +app+ under +contents+ (Assembly.app_entries).
    private def copy_app(contents)
      app_entries.each { |entry| add(contents, entry) }
    end

    # The project's entries (Assembly.app_entries), read once, having said
    # what of it stays out.
    private def app_entries
      @app_entries ||= begin
        entries = @project.entries(skip: [@out], needs: @needs)
        @project.notes.each { |note| @log&.puts note }
        Assembly.app_entries(entries, @app_files, @replacements)
      end
    end
  end
end
