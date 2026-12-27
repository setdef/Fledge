# frozen_string_literal: true

require_relative "app"
require_relative "cache_tag"
require_relative "config"
require_relative "disk"
require_relative "entry"
require_relative "error"
require_relative "ignored_files"

module Fledge
  # The files of an app's project that ship in the app.
  #
  # An app holds a copy of its project's folder, so that the program finds
  # beside it whatever it finds there under <tt>bundle exec</tt>. A
  # developer's folder holds more than the project, though: version
  # control's history, the gems Bundler installed there, earlier builds,
  # and the files git ignores, credentials among them.
  #
  # This class walks the folder and leaves those out: App::NEVER_SHIPPED,
  # every repository's <tt>.git</tt>, the folders it is told to skip, such
  # as the one this build goes to, each folder a Fledge::CacheTag marks,
  # such as one an earlier build went to, and what git ignores
  # (Fledge::IgnoredFiles). Three kinds of file
  # ship though git ignores them: those <tt>fledge.kdl</tt> lists with
  # +ship-ignored+, each program with the Gemfile and its lockfile, and
  # what the build found the app needs. #notes says what the build left out
  # on git's account, and what it ships that nobody listed. Every part of
  # a build that reads a file of the project asks this class whether the
  # app ships it (#never_ships?, #left_out), so that none reads, cleans, or
  # judges a file the app doesn't have.
  #
  # Use it where a build copies the project (Fledge::Assembly.app_entries).
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   project = Fledge::ProjectFiles.new(Fledge::App.at("my_app"))
  #   project.entries(skip: [File.expand_path("dist")]).map(&:path) # => ["fledge.kdl", "main.rb"]
  #   project.notes.first # => "Leaving out what git ignores: .env and log/. ..."
  #--
  # SPDX-SnippetEnd
  #++
  class ProjectFiles
    # Creates the project's files.
    #
    # [app] The Fledge::App whose project ships.
    # [ignored] What git ignores there, a Fledge::IgnoredFiles.
    # [skip] Absolute paths to leave out, such as the folder this build
    #        goes to.
    def initialize(app, ignored: IgnoredFiles.new(app.root, leave_out: -> (path) { never_ships?(path) }), skip: [], disk: Disk.new)
      @app = app
      @ignored = ignored
      @skip = skip
      @disk = disk
      @listed = Paths.new(app.config.ship_ignored || [])
      @note = Note.new
    end

    # Asks git what it ignores in the project, so that a build that can't
    # be told fails before it compiles a gem.
    def ask
      @ignored.ask
      self
    end

    # What git ignores that is +path+, relative to the project's root, or
    # holds it (IgnoredFiles#holder), when that keeps +path+ out of the app:
    # +nil+ for a path <tt>fledge.kdl</tt> lists.
    def left_out(path)
      @ignored.holder(path) unless @listed.cover?(path)
    end

    # Whether the project never ships the file or folder at +path+,
    # relative to its root, whatever git ignores and <tt>fledge.kdl</tt>
    # lists: a folder it was told to skip, such as the one builds go to,
    # one of App::NEVER_SHIPPED, a <tt>.git</tt>, or a folder that holds a
    # Fledge::CacheTag. What lies below such a folder never ships either.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   project.never_ships?("dist") # => true
    #--
    # SPDX-SnippetEnd
    #++
    def never_ships?(path)
      full = File.join(@app.root, path)
      @skip.include?(full) || App::NEVER_SHIPPED.include?(path) || File.basename(path) == ".git" || (!File.symlink?(full) && CacheTag.tagged?(full))
    end

    # The files, folders, and links that ship, each a Fledge::Entry with
    # its path relative to the project's root. Raises Fledge::Error when
    # <tt>fledge.kdl</tt> lists an ignored file that another rule leaves
    # out.
    #
    # [skip] More absolute paths to leave out, beside those the project
    #        was made with.
    # [needs] Paths relative to the root that the build found the app needs,
    #         though git may ignore them.
    def entries(skip: [], needs: [])
      @note = Note.new
      needed = Paths.new([*@app.programs.map(&:entry), *@app.bundle_files, *needs])
      found = Entry.walk(@app.root) { |path, full| skip.include?(full) || never_ships?(path) || leave_out?(path, full, needed) }
      check(found)
      @disk.recorded(@app.root, found)
    end

    # What the last #entries did with the files git ignores, for the person
    # who builds, a line each: the ones it left out, and the ones it shipped
    # that <tt>fledge.kdl</tt> does not list.
    def notes
      @note.lines
    end

    # Whether git's rules leave out +path+, which is at +full+, where no
    # list names it or what it holds; the note gets it when they do, or when
    # it ships because it is +needed+.
    private def leave_out?(path, full, needed)
      return false unless left_out(path)

      if needed.include?(path)
        @note.ship(path)
        return false
      end
      return false if needed.within?(path) || @listed.within?(path)

      @note.leave_out((File.directory?(full) && !File.symlink?(full)) ? "#{path}/" : path)
      true
    end

    # Refuses a +ship-ignored+ path that nothing of +entries+ is or is
    # under: a file a developer listed, and the app would not have.
    private def check(entries)
      shipped = Paths.new(entries.map(&:path))
      missing = @listed.list.reject { |path| shipped.include?(path) || shipped.within?(path) }
      return if missing.empty?

      raise Error, "#{File.join(@app.root, Config::FILE)}: ship-ignored lists #{Config::Node.sentence(missing)}, which would not ship. " \
        "Nothing ships from .git, Bundler's folders (.bundle, vendor/bundle, vendor/cache), fledge vendor's (vendor/fledge), the folder the build writes to, or a folder " \
        "that holds a CACHEDIR.TAG. A path's capitals must be the folder's own, too."
    end
  end
end

require_relative "project_files/note"
require_relative "project_files/paths"
