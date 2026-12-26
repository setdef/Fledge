# frozen_string_literal: true

require_relative "../config"
require_relative "../property_list"

module Fledge
  module PropertyList
    # The list in the project's +file+, which the +node+ of fledge.kdl's
    # macos node names.
    def self.in_project(root, file, node:)
      path = File.join(root, file)
      raise Error, "#{Config::FILE}: macos: #{node} names #{file}, and the project has no such file. Make it, or correct the path." unless File.file?(path)

      read(File.binread(path))
    rescue Unreadable => e
      raise Error, "#{Config::FILE}'s #{node} takes a property list in XML, as Xcode writes one, and fledge can't read #{file}: #{e.message}. " \
        "On a Mac, plutil -lint checks one, and plutil -convert xml1 turns a binary one into XML."
    end
  end
end
