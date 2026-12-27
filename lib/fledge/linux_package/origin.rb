# frozen_string_literal: true

module Fledge
  module LinuxPackage
    # Which app a console app's package holds, among those whose package has
    # its name: an installed one is this app when it has this one's
    # publisher, or records one of its identifiers.
    #
    # +publisher+ is any text of one line, and each of +identifiers+, in
    # lower case, a word a shell reads as itself (Config.identifier).
    class Origin < Data.define(:publisher, :identifiers) # :nodoc:
      def self.of(app)
        identifiers = app.programs.filter_map { |program| program.identity.identifier&.downcase }.uniq
        new(publisher: LinuxPackage.line(app.identity.publisher.to_s), identifiers:)
      end

      # Puts into +tree+ the record of the identifiers, one to a line, of the
      # package +package+, when the app has any.
      def add(tree, package)
        return if identifiers.empty?

        tree.file(record(package), identifiers.map { |identifier| "#{identifier}\n" }.join)
      end

      # The condition, of a shell, that holds when the installed package
      # +package+, under the folder +root+, is another app: the shell's
      # +publisher+ holds that package's.
      def another(package, root:)
        differs = "[ \"$publisher\" != '#{publisher.gsub("'") { "'\\''" }}' ]"
        return differs if identifiers.empty?

        patterns = identifiers.map { |identifier| "-e '#{identifier}'" }.join(" ")
        "#{differs} && ! grep -qsxF #{patterns} \"#{root}/#{record(package)}\""
      end

      private def record(package)
        "usr/share/#{package}/identifiers"
      end
    end
  end
end
