# frozen_string_literal: true

require "json"
require_relative "../archive"
require_relative "../error"

module Fledge
  class RuntimeJoin
    # The file at a kit's top that gives the URL and SHA-256 of the
    # archive of Outfit's the kit was built on. No runtime holds it.
    MANIFEST = "fledge-kit.json"

    # What a kit says of itself: the folder at its top, which its runtime
    # has too, and the archive of Outfit's it was built on and tested with.
    class Kit < Data.define(:path, :top, :url, :sha256)
      # What the kit at +path+ says. Raises Fledge::Error when it is no kit.
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::RuntimeJoin::Kit.read("fledge-kit-0.33.0-x86_64-linux.tar.gz").release # => "v0.5.0"
      #--
      # SPDX-SnippetEnd
      #++
      def self.read(path)
        manifest = Archive.names(path).find { |name| File.basename(name) == MANIFEST } or
          raise Error, "#{path} is no kit: it holds no #{MANIFEST}"
        outfit = JSON.parse(Archive.read(path, manifest)).fetch("outfit")
        new(path:, top: File.dirname(manifest), url: outfit.fetch("url"), sha256: outfit.fetch("sha256"))
      end

      # The name Outfit publishes its archive under.
      def name
        File.basename(url)
      end

      # The release of Outfit's that publishes its archive, by the archive's
      # URL, or +nil+ for a URL that is no release's.
      def release
        url[%r{/releases/download/([^/]+)/}, 1]
      end
    end
  end
end
