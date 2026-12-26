# frozen_string_literal: true

require_relative "../command"
require_relative "../nsis"
require_relative "../windows_sdk"

module Fledge
  class Msix
    # The Windows SDK's MakeAppx as the writer of an MSIX package, which
    # it packs through a mapping file of what goes where.
    class MakeAppx # :nodoc:
      # A writer that finds MakeAppx through +env+.
      def initialize(env)
        @env = env
      end

      # Writes to +to+ the package that holds +files+, the file on this
      # computer of each path in the package, with the mapping file in the
      # folder +work+. Raises Fledge::Error when MakeAppx is missing or
      # fails.
      def pack(files, to:, work:)
        makeappx = WindowsSdk.tool("makeappx.exe", @env, needed_by: "an msix installer")
        mapping = File.join(work, "mapping.txt")
        File.binwrite(mapping, mapping(files))
        Command.run(makeappx, "pack", "/o", "/h", "SHA256", "/f", Nsis.host_path(mapping), "/p", Nsis.host_path(to), install: WindowsSdk::INSTALL)
      end

      # MakeAppx's mapping file of +files+.
      def mapping(files)
        lines = files.map { |to, from| %("#{Nsis.host_path(from)}" "#{to.tr('/', '\\')}") }
        ["[Files]", *lines, ""].join("\r\n")
      end
    end
  end
end
