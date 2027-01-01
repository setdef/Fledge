# frozen_string_literal: true

module Fledge
  class Packages
    class Placeholder # :nodoc:
      MARK = "# Written by fledge build: "

      def self.in?(package)
        spec = package.spec
        path = new(spec.name).path
        spec.files.include?(path) && package.gem_files.fetch(path, "").start_with?(MARK)
      end

      def initialize(name)
        @name = name
      end

      def path
        "lib/fledge_app/#{@name}.rb"
      end

      def source
        "#{MARK}#{@name} is the command this gem installs, and has no library.\n"
      end
    end
  end
end
