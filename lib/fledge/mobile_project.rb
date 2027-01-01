# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "archive"
require_relative "assembly"
require_relative "cache_tag"
require_relative "default_contents"
require_relative "entry"
require_relative "error"
require_relative "mobile_extensions"
require_relative "mobile_platform"
require_relative "packed_gems"
require_relative "project_files"

module Fledge
  # Puts one app into a phone's runtime: an Xcode project or a Gradle
  # project that builds the app for iPhones and iPads, or for Android.
  #
  # A phone runs no launcher of Fledge's: Ruby is a library linked into an
  # app that Xcode or Gradle builds and the developer signs
  # (docs/contributors/design/phone-runtimes.md). So a
  # phone's build is not an app but the project that builds one, as
  # Briefcase's <tt>create iOS</tt> and <tt>create android</tt>, Flutter's
  # and React Native's templates, and Tauri's <tt>ios init</tt> and
  # <tt>android init</tt> write one, around the runtime's XCFramework or
  # AAR. The app inside it is what the desktop's built app holds
  # beside its launcher, in a folder named ROOT: Assembly::CONFIG, the
  # project in +app+, and the app's gems in Ruby's gem folder, which the
  # build puts beside the runtime's Ruby and the embedding API's
  # <tt>fledge_ruby_run_app</tt> runs as the launcher would.
  #
  # This class does what both projects share: it unpacks the runtime with
  # tar, copies the project's template (<tt>lib/fledge/templates/</tt>),
  # has Fledge::MobileExtensions compile the app's gems' extensions
  # against it when the app has any, fills in the app's identity where the
  # template marks it (<tt>@@NAME@@</tt>), and writes ROOT, with the
  # runtime's notices, so the app carries them. When <tt>fledge.kdl</tt>
  # names a host for the system (MobileProject::Host), it copies the
  # host's files over the project, and leaves a folder that is only the
  # host's out of the app's copy of the project, before it fills the
  # marks, so they replace Fledge's own; and it says which they replaced. Fledge::MobileProject::IOS and
  # Fledge::MobileProject::Android place the runtime and the icons as each
  # system's tools expect, and IOS writes the Xcode project.
  # It writes <tt>OUT/NAME-ios/</tt> or <tt>OUT/NAME-android/</tt>,
  # replacing an earlier one, refuses to let an added file replace one of
  # the runtime's, and removes what it wrote if the build fails.
  #
  # Use it once in <tt>fledge ios project</tt> or <tt>fledge android
  # project</tt>.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   platform = Fledge::MobilePlatform.find("android")
  #   app = Fledge::App.at("examples/hello")
  #   Fledge::MobileProject.for(platform).new(
  #     app:,
  #     runtime: Fledge::Runtimes.new.archive(platform),
  #     out: File.expand_path("dist"),
  #     host: Fledge::MobileProject::Host.for(app, platform)
  #   ).call
  #   # => "/path/to/dist/Hello-android"
  #--
  # SPDX-SnippetEnd
  #++
  class MobileProject
    # Where the projects' templates are, a folder for each system.
    TEMPLATES = File.join(File.dirname(__FILE__), "templates")

    # The project's folder that becomes the app's Ruby root on the phone,
    # with Ruby's library beside it.
    ROOT = "fledge"

    # A mark in a template's file for a value of the app's.
    TOKEN = /@@([A-Z_]+)@@/

    # The writer of +platform+'s project: IOS or Android.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobileProject.for(Fledge::MobilePlatform.find("ios")) # => Fledge::MobileProject::IOS
    #--
    # SPDX-SnippetEnd
    #++
    def self.for(platform)
      (platform.name == "ios") ? IOS : Android
    end

    # +text+ with each TOKEN replaced by its value in +values+. Raises
    # KeyError for a token that +values+ lacks.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobileProject.filled("name: @@NAME@@", "NAME" => "Hello") # => "name: Hello"
    #--
    # SPDX-SnippetEnd
    #++
    def self.filled(text, values)
      text.gsub(TOKEN) { values.fetch(::Regexp.last_match(1).to_s) }
    end

    # Creates the writer.
    #
    # [app] The Fledge::App to ship.
    # [runtime] The path of the phone's runtime archive.
    # [out] The folder builds go to, as an absolute path.
    # [app_files] Contents for files in the app's folder, by path relative
    #             to it, in place of the project's own file at that path or
    #             beside the rest.
    # [files] More entries for ROOT, such as the app's gems, with paths
    #         relative to it, which may not replace anything the runtime
    #         holds.
    # [extensions] The Fledge::MobileExtensions that compiles the gems'
    #              extensions against the runtime, which the project links
    #              into the app or carries as files, or +nil+ for an app
    #              with none.
    # [host] The MobileProject::Host to lay over the project, or +nil+
    #        for an app with none.
    # [bundler] The version of the Bundler the app runs with in place of
    #           the runtime's own, which +files+ install
    #           (Fledge::AppGems#bundler), or +nil+ for the runtime's.
    # [log] Where to say which of Fledge's files the project's host
    #       replaced, and what of the project stays out, such as <tt>$stderr</tt>, or +nil+ for nowhere.
    # [gem_folders] Each gem's folder in ROOT and what a message calls the
    #               gem (Fledge::AppGems#gem_folders), whose compiled files
    #               an Android project judges where Ruby opens them from
    #               ROOT (MobileProject::AndroidLinkage#zipped).
    # [project] The Fledge::ProjectFiles the app gets its copy of the
    #           project from.
    def initialize(app:, runtime:, out:, app_files: {}, files: [], extensions: nil, host: nil, bundler: nil, log: nil, gem_folders: {},
      project: ProjectFiles.new(app)
    )
      @app = app
      @gem_folders = gem_folders
      @project = project
      @bundler = bundler
      @runtime = runtime
      @out = out
      @app_files = app_files
      @files = files
      @extensions = extensions
      @host = host
      @log = log
      @built = nil # : MobileExtensions::Built?
    end

    # The project's folder name: <tt>NAME-ios</tt> or <tt>NAME-android</tt>.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   project.base_name # => "Hello-ios"
    #--
    # SPDX-SnippetEnd
    #++
    def base_name
      "#{@app.name}-#{system}"
    end

    # Writes the project and returns its folder. Raises Fledge::Error when
    # the app has no identifier, or one the system cannot take, its host
    # is one Fledge refuses (MobileProject::Host#check), an icon
    # file is missing, the runtime is not the phone's, an added file would
    # replace one of the runtime's, or a tool fails.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   project.call # => "/path/to/dist/Hello-ios"
    #--
    # SPDX-SnippetEnd
    #++
    def call
      identifier
      @host&.check(included_files)
      FileUtils.rm_rf(folder)
      CacheTag.make_folder(@out)
      Dir.mktmpdir(".fledge-build-", @out) do |work|
        project = File.join(work, base_name)
        build(runtime_tree(work), project)
        FileUtils.mv(project, folder)
      end
      folder
    rescue
      FileUtils.rm_rf(folder)
      raise
    end

    private def build(tree, project)
      DefaultContents.check(tree, opt_in: @app.config.opt_in_components?)
      FileUtils.cp_r(File.join(TEMPLATES, system), project, preserve: true)
      built = @built = @extensions&.call(tree)
      left = built ? built.left : [] # : Array[Entry]
      FileUtils.rm(PackedGems.unpacked_too(tree).map { |path| File.join(tree, path) })
      place_runtime(tree, project)
      place_extensions(project) if @built
      root = File.join(project, ROOT)
      FileUtils.mkdir_p(root)
      File.binwrite(File.join(root, Assembly::CONFIG), Assembly.launch_config(@app, writer: phone.project_command, bundler: @bundler))
      FileUtils.cp_r(File.join(tree, "notices"), root)
      host = @host
      skip = [@out]
      skip.concat(host.left_out) if host
      # A file a gem's build rewrote takes the place of the gem's own.
      rewritten = left.map(&:path)
      gems = @files.reject { |entry| rewritten.include?(entry.path) }
      entries = @project.entries(skip:)
      @project.notes.each { |note| @log&.puts note }
      [*Assembly.app_entries(entries, @app_files), *gems, *left].each { |entry| add(project, root, entry) }
      place_commands(root)
      place_links(root) if @built
      place_apart(root) if @built
      place_host(host, project) if host
      template_files.each { |path| fill(path, project) }
      place_icons(project)
      finish(project)
    end

    # What a message calls the project's file at +path+: the host's, where
    # the host has one, since that is the file the developer can change.
    private def shown(path)
      host = @host
      host&.holds?(path) ? "#{host.name}/#{path}" : path
    end

    # Lays +host+ over +project+, before Fledge fills its marks, so a
    # host's copy of one of #template_files keeps them, and says which of
    # Fledge's files it replaced.
    private def place_host(host, project)
      replaced = host.place(project)
      @log&.puts "#{host.name} replaces Fledge's #{replaced.join(', ')}" unless replaced.empty?
    end

    # The runtime archive, unpacked into +work+: its one top folder.
    private def runtime_tree(work)
      into = File.join(work, "runtime")
      Archive.unpack(@runtime, into:)
      Dir.glob(File.join(into, "*")).first || raise(Error, "#{@runtime} holds no runtime")
    end

    # Writes +entry+ under ROOT, refusing one that would replace a file of
    # ROOT's or of the runtime's Ruby in +project+ (#ruby_root), which the
    # app's Ruby is ROOT merged into; a folder may be one of theirs.
    private def add(project, root, entry)
      taken = [File.join(root, entry.path), File.join(ruby_root(project), entry.path)].any? do |path|
        File.symlink?(path) || (File.exist?(path) && !(entry.type == :directory && File.directory?(path)))
      end
      raise Error, "#{entry.path} is in #{@runtime} already, so the build can't add its own" if taken || listed?(entry.path)

      write_entry(entry, root)
    end

    # Writes +entry+ under +root+, as the system's project takes it.
    private def write_entry(entry, root)
      entry.write_into(root)
    end

    # Whether the project lists a link at +path+ that no disk has
    # (IOSEntries).
    private def listed?(_path)
      false
    end

    # Raises Fledge::Error when a host's link is at +path+ in +project+ or on
    # the way there, for a file or folder that fledge writes there itself,
    # which would go where the link leads.
    private def refuse_link(path, project)
      link = Entry.link_at(project, path) or return
      raise Error, "#{shown(link)} is a link, and fledge writes #{path} in the project itself. Take the link out of the host."
    end

    # Replaces each TOKEN in the file at +path+ in +project+ with the app's
    # value (#tokens). Raises KeyError for a token the template has and
    # the writer does not fill, and Fledge::Error for a file in a folder that
    # a host's link has outside the project.
    private def fill(path, project)
      refuse_link(path, project) if Entry.leads_out?(project, File.dirname(path))
      path = File.join(project, path)
      return unless File.file?(path) && !File.symlink?(path)

      # In binary, so that a project written on Windows holds the lines of
      # one written elsewhere.
      File.binwrite(path, MobileProject.filled(File.read(path, mode: "rb", encoding: Encoding::UTF_8), tokens))
    end

    # Writes the app's icon, the file +png+, at +path+ in +project+, in
    # place of whatever is there, never through a link. Raises
    # Fledge::Error when a file, a link to nothing, or a link out of the
    # project, which a host put in a folder of +path+, leaves no place for it.
    private def place_icon(png, path, project)
      target = File.join(project, path)
      raise Errno::EXDEV, path if Entry.leads_out?(project, File.dirname(path))

      FileUtils.mkdir_p(File.dirname(target))
      FileUtils.rm_rf(target)
      FileUtils.cp(png, target)
    rescue SystemCallError
      parts = path.split("/")
      blocking = (1..(parts.size)).map { |size| parts.first(size).join("/") }.find { |part| !File.directory?(File.join(project, part)) || Entry.leads_out?(project, part) } || path
      raise Error, "#{shown(blocking)} is in the way of the app's icon, which fledge writes to #{path}. Make it a folder fledge can write " \
        "the icon into, or take it out of the host, or leave the icon out of #{Config::FILE}."
    end

    # The app's identifier, which each phone requires. Raises Fledge::Error
    # when fledge.kdl gives none.
    private def identifier
      @app.identity.identifier || raise(Error, "#{File.join(@app.root, Config::FILE)}: #{platform_title} needs an identifier, " \
        "the reverse-DNS name the system and its store know the app by, such as identifier #{@app.identity.suggestion.inspect}")
    end

    # What each system's writer says: its name, as MobilePlatform names
    # it; the files of its template with marks (TOKEN) in them; the values
    # of the marks; where the runtime's library and Ruby go in the
    # project, and where that Ruby is once there; where the app's icon
    # goes; and what finishes the project.
    private def system
      raise(NotImplementedError, "#{self.class} names no system")
    end

    private def phone
      MobilePlatform.find(system) or raise(NotImplementedError, "#{self.class} names no phone")
    end

    private def template_files
      raise(NotImplementedError, "#{self.class} names no template files")
    end

    private def tokens
      raise(NotImplementedError, "#{self.class} fills no marks")
    end

    # The files of #template_files that hold Fledge's part of the
    # project for the project's other files to include, through the
    # system's own tool (XcodeGen's +include+, Gradle's
    # <tt>apply from</tt>), so that a host adds to Fledge's part and
    # never copies it: none, unless the system says otherwise.
    private def included_files
      []
    end

    private def place_runtime(_tree, _project)
      raise(NotImplementedError, "#{self.class} places no runtime")
    end

    # Links the compiled extensions (@built) into the project, as each
    # system needs them linked.
    private def place_extensions(_project)
      raise(NotImplementedError, "#{self.class} links no extensions")
    end

    # Finishes ROOT, +root+, once the app and its gems are in it, as the
    # system needs for the extensions (@built): nothing, unless the
    # system says otherwise.
    private def place_links(_root); end

    # Finishes ROOT, +root+, with what each target's build of a gem left
    # for itself (MobileExtensions::Built#apart), as the system can carry
    # it: nothing, unless the system says otherwise, which leaves such a
    # file out of an iOS app.
    private def place_apart(_root); end

    # Finishes ROOT, +root+, once the app and its gems are in it, as the
    # system needs for the gems' commands in its <tt>bin/</tt>: nothing,
    # unless the system says otherwise.
    private def place_commands(_root); end

    private def ruby_root(_project)
      raise(NotImplementedError, "#{self.class} has no Ruby")
    end

    private def place_icons(_project)
      raise(NotImplementedError, "#{self.class} places no icons")
    end

    private def finish(_project)
      raise(NotImplementedError, "#{self.class} finishes nothing")
    end

    private def platform_title
      (system == "ios") ? "an iOS app" : "an Android app"
    end

    private def folder
      File.join(@out, base_name)
    end
  end
end

require_relative "mobile_project/host"
require_relative "mobile_project/gem_host"
require_relative "mobile_project/ios"
require_relative "mobile_project/android"
