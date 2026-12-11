# frozen_string_literal: true

require_relative "app"
require_relative "cache_tag"
require_relative "entry"

module Fledge
  # The files of an app's project that ship in the app.
  #
  # An app holds a copy of its project's folder, so that the program finds
  # beside it whatever it finds there under <tt>bundle exec</tt>. A
  # developer's folder holds more than the project, though: version
  # control's history, the gems Bundler installed there, and earlier
  # builds.
  #
  # This class walks the folder and leaves those out: App::NEVER_SHIPPED,
  # the paths the build asks it to skip, and each folder a
  # Fledge::CacheTag marks, such as one an earlier build went to.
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
  #   app = Fledge::App.at("my_app")
  #   Fledge::ProjectFiles.new(app, skip: [File.expand_path("dist")]).entries.map(&:path) # => ["fledge.kdl", "main.rb"]
  #--
  # SPDX-SnippetEnd
  #++
  class ProjectFiles
    # Creates the project's files.
    #
    # [app] The Fledge::App whose project ships.
    # [skip] Absolute paths to leave out, such as the folder builds go to.
    def initialize(app, skip: [])
      @app = app
      @skip = skip
    end

    # The files, folders, and links that ship, each a Fledge::Entry with
    # its path relative to the project's root.
    def entries
      Entry.walk(@app.root) { |path, full| never_ships?(path, full) }
    end

    private def never_ships?(path, full)
      @skip.include?(full) || App::NEVER_SHIPPED.include?(path) || (!File.symlink?(full) && CacheTag.tagged?(full))
    end
  end
end
