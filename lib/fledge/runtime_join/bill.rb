# frozen_string_literal: true

require "digest"
require "json"
require_relative "../sbom"
require_relative "misfit"

module Fledge
  class RuntimeJoin
    # The bill of materials that a kit holds, an SPDX 2.3 document, which
    # lists what Fledge adds to a ruby and refers to Outfit's bill for the
    # rest: for the ruby, and for each library of it that a program of
    # Fledge's loads. #refer makes it refer to the bill of the ruby it is
    # joined with.
    class Bill # :nodoc:
      # The SPDX identifier by which a runtime's bill refers to Outfit's.
      OUTFIT = "DocumentRef-outfit-ruby"

      # +document+ is the bill, +outfit+ Outfit's, as the text its file
      # holds, and +folder+ the one that a runtime keeps the ruby in.
      def initialize(document, outfit, folder:)
        @document = document
        @outfit = JSON.parse(outfit)
        @sha1 = Digest::SHA1.hexdigest(outfit)
        @folder = folder
      end

      # A bill as the text of its file.
      def self.text(document)
        "#{JSON.pretty_generate(document)}\n"
      end

      # The bill, referring to Outfit's: +loads+ holds the path in the
      # runtime of each library it says is loaded, by the identifier it gives
      # it, and the end of its namespace, +from+, becomes +to+. Raises Misfit
      # when a bill lacks what that takes.
      def refer(loads, from:, to:)
        @document["documentNamespace"] = namespace(from, to)
        reference["spdxDocument"] = @outfit.fetch("documentNamespace")
        reference.fetch("checksum")["checksumValue"] = @sha1
        relationships.each { |each| each["relatedSpdxElement"] = "#{OUTFIT}:#{element(each, loads)}" }
        @document
      end

      private def namespace(from, to)
        given = @document.fetch("documentNamespace")
        raise(Misfit, "#{Sbom::PATH} of Fledge's kit has no namespace that ends in #{from}") unless given.end_with?("-#{from}")

        "#{given.delete_suffix(from)}#{to}"
      end

      private def reference
        @reference ||= @document.fetch("externalDocumentRefs").find { |each| each.fetch("externalDocumentId") == OUTFIT } ||
          raise(Misfit, "#{Sbom::PATH} of Fledge's kit doesn't refer to Outfit's")
      end

      # Each relationship to something that Outfit's bill lists.
      private def relationships
        @document.fetch("relationships").select { |each| each.fetch("relatedSpdxElement").start_with?("#{OUTFIT}:") }
      end

      # The identifier in Outfit's bill of what +relationship+ leads to: the
      # ruby, which the runtime contains, or a library that a file loads.
      private def element(relationship, loads)
        return described if relationship.fetch("relationshipType") == "CONTAINS"

        id = relationship.fetch("relatedSpdxElement").delete_prefix("#{OUTFIT}:")
        path = loads.fetch(id) { raise Misfit, "#{MANIFEST} of Fledge's kit gives no path for #{id}" }
        files.fetch(path) { raise Misfit, "it has no #{path}, which Fledge's programs load" }
      end

      # The identifier of the one thing that Outfit's bill describes, its ruby.
      private def described
        @outfit.fetch("relationships").to_h { |each| [each.fetch("relationshipType"), each.fetch("relatedSpdxElement")] }.fetch("DESCRIBES")
      end

      # The identifier of each file Outfit's bill lists, by its path in a
      # runtime.
      private def files
        @files ||= @outfit.fetch("files").to_h do |file|
          [RuntimeJoin.path(file.fetch("fileName").delete_prefix("./"), folder: @folder), file.fetch("SPDXID")]
        end
      end
    end
  end
end
