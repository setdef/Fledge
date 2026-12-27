# frozen_string_literal: true

module Fledge
  class InstallScripts
    # A repository on GitHub, by its +owner+ and +name+, whose releases have an
    # app's archives.
    class Repository < Data.define(:owner, :name)
      ##
      # :attr_reader: owner
      # The account that has it, such as <tt>example</tt>.

      ##
      # :attr_reader: name
      # Its name, such as <tt>alibi</tt>.

      # The address of a repository, or of anything in one, such as the tag
      # that a gemspec's +source_code_uri+ can end with. GitHub allows these
      # characters in the two names.
      ADDRESS = %r{\Ahttps?://(?:www\.)?github\.com/([A-Za-z0-9-]+)/([A-Za-z0-9._-]+?)(?:\.git)?(?:[/?#]\S*)?\z}i

      # The Repository that +address+ is in, or +nil+ when it is in none.
      def self.at(address)
        owner, name = ADDRESS.match(address.to_s)&.captures
        new(owner:, name:) if owner && name
      end

      # The address of its releases.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::InstallScripts::Repository.at("https://github.com/example/alibi").releases
      #   # => "https://github.com/example/alibi/releases"
      #--
      # SPDX-SnippetEnd
      #++
      def releases
        "https://github.com/#{owner}/#{name}/releases"
      end
    end
  end
end
