# frozen_string_literal: true

require_relative "../ignored_files"

module Fledge
  class ProjectFiles
    # Some files and folders of a project, by their paths in it, and how
    # any other path stands to them, however its accents are spelled
    # (IgnoredFiles.spelled).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   paths = Fledge::ProjectFiles::Paths.new(["public/assets"])
    #   paths.cover?("public/assets/app.css") # => true
    #   paths.within?("public")               # => true
    #   paths.include?("public")              # => false
    #--
    # SPDX-SnippetEnd
    #++
    class Paths
      # The paths, as they were given.
      attr_reader :list

      # Creates the paths +list+.
      def initialize(list)
        @list = list
        @spelled = list.map { |path| IgnoredFiles.spelled(path) }
      end

      # Whether +path+ is one of them.
      def include?(path)
        @spelled.include?(IgnoredFiles.spelled(path))
      end

      # Whether +path+ is one of them or is in one of them.
      def cover?(path)
        inside = folder(path)
        @spelled.any? { |one| inside.start_with?(folder(one)) }
      end

      # Whether one of them is in the folder +path+.
      def within?(path)
        outside = folder(path)
        @spelled.any? { |one| one.start_with?(outside) }
      end

      private def folder(path)
        "#{IgnoredFiles.spelled(path)}/"
      end
    end
  end
end
