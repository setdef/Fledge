# frozen_string_literal: true

require "json"
require_relative "archive"
require_relative "error"
require_relative "license_policy"

module Fledge
  # The software bill of materials a runtime holds: every component of it,
  # each with its license, as the license audit found them when Fledge's
  # CI built the runtime.
  #
  # A developer whose project builds on a platform's opt-in runtime
  # (ADR 111) takes on what its components' licenses ask, so
  # <tt>fledge build</tt> names the components Outfit rules "opt-in only"
  # each time. The runtime says which it holds, in this file, which every
  # app built on it holds too, so Fledge keeps no second list of them
  # that could differ.
  #
  # This class reads the file, an SPDX 2.3 document in JSON, and picks
  # the components whose licenses Outfit rules "opt-in only"
  # (Fledge::LicensePolicy). A component's published source is a package
  # of its own there, which it leaves out, and so is a tool that only
  # makes an app, which no app built on a default runtime contains
  # (TOOL_ONLY).
  #
  # A runtime on a ruby that Outfit built keeps Outfit's bill of
  # materials for that ruby (REFERRED), and its own bill lists what Fledge
  # adds and refers to Outfit's as an external document for the rest, so
  # the components of both count.
  #
  # Use it through Fledge::RuntimeContents#sbom or Fledge::BuiltApp#sbom.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   sbom = Fledge::Sbom.new(File.read("dist/Hello-x86_64-linux/notices/sbom.spdx.json"), "dist/Hello-x86_64-linux")
  #   sbom.opt_in_only.map(&:name) # => ["libfuse", "libxcrypt"]
  #--
  # SPDX-SnippetEnd
  #++
  class Sbom
    # The file's path in a runtime's top folder, and in an app's.
    PATH = "notices/sbom.spdx.json"

    # The path of Outfit's bill of materials for a ruby Outfit built, in a
    # runtime's top folder and in an app's, where a runtime on that ruby
    # keeps it.
    REFERRED = "notices/outfit/sbom.spdx.json"

    # The words a package's comment holds when it is a tool that only makes
    # an app, which a default runtime holds, though its license is one
    # Outfit rules "opt-in only", and no app built on that runtime contains
    # (runtime/licenses.yml's tool_only).
    TOOL_ONLY = "a tool that only makes an app"

    # How the name of the bill of an opt-in runtime, and of an opt-in ruby
    # of Outfit's, ends (ADR 111).
    OPT_IN = /[_-]optin\z/

    # How the SPDX identifier of a component's published source ends, as
    # runtime/licenses.yml names each component of the kind +source+.
    SOURCE = "-source"

    # A component: its +name+, less what the bill says of its use, and its
    # +license+, an SPDX expression.
    class Component < Data.define(:name, :license)
      ##
      # :attr_reader: name
      # The component's name, such as <tt>libxcrypt</tt>.

      ##
      # :attr_reader: license
      # The component's license, an SPDX expression, such as
      # <tt>LGPL-2.1-or-later</tt>.

      # The component as a message names it, its license after it in
      # parentheses.
      def to_s
        "#{name} (#{license})"
      end
    end

    # The bill that +text+ holds, read from +place+, which a message names,
    # with +referred+, the text of the bill at REFERRED, where +place+ has
    # one. Raises Fledge::Error when a bill is not JSON, or when +text+
    # refers to an external document and +referred+ is nil.
    def initialize(text, place, referred: nil)
      bill = Sbom.document(text, "#{place}'s #{PATH}", "Fledge")
      @bills = [bill]
      return unless bill.fetch(:refers)

      raise Error, "#{place} has no #{REFERRED}, the bill of materials of its ruby, which its #{PATH} refers to" unless referred

      @bills << Sbom.document(referred, "#{place}'s #{REFERRED}", "Outfit")
    end

    # The bill of the runtime whose files are in +folder+, a runtime's top
    # folder or an app's folder that holds +notices+. Raises Fledge::Error
    # when it has none, or a damaged one.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Sbom.in("dist/Hello-x86_64-linux").opt_in? # => false
    #--
    # SPDX-SnippetEnd
    #++
    def self.in(folder)
      own, referred = [PATH, REFERRED].map { |file| File.join(folder, file) }.map { |path| File.read(path, encoding: "UTF-8") if File.file?(path) }
      raise Error, "#{folder} holds no #{PATH}, which says what its runtime holds" unless own

      new(own, folder, referred:)
    end

    # The bill that the runtime archive at +path+ holds. Raises
    # Fledge::Error when it holds none, or a damaged one.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Sbom.of_archive("fledge-runtime-0.1.0-x86_64-linux.tar.gz").opt_in_only # => []
    #--
    # SPDX-SnippetEnd
    #++
    def self.of_archive(path)
      names = Archive.names(path)
      own, referred = [PATH, REFERRED].map do |file|
        entry = names.find { |name| name.split("/", 2).last == file }
        Archive.read(path, entry).force_encoding(Encoding::UTF_8) if entry
      end
      raise Error, "#{path} is not a Fledge runtime: it holds no #{PATH}" unless own

      new(own, path, referred:)
    end

    # What the SPDX document +text+ says: its +name+, its +packages+,
    # whether it +refers+ to an external document, the SHA-256 of each of
    # its +files+ by the file's SPDX identifier, and its +relationships+,
    # each a type and the identifiers it goes from and to. Raises
    # Fledge::Error, naming +file+ and the +writer+ who wrote it, when +text+ isn't a document that lists
    # packages.
    def self.document(text, file, writer)
      document = JSON.parse(text)
      raise TypeError unless document.is_a?(Hash) && document.fetch("packages").is_a?(Array)

      {
        name: document.fetch("name", ""),
        packages: document.fetch("packages"),
        refers: !document.fetch("externalDocumentRefs", []).empty?,
        files: document.fetch("files", []).to_h { |held| [held.fetch("SPDXID"), sha256(held)] },
        relationships: document.fetch("relationships", []).map { |each| [each.fetch("relationshipType"), each.fetch("spdxElementId"), each.fetch("relatedSpdxElement")] },
      }
    rescue JSON::ParserError, KeyError, TypeError
      raise Error, "#{file} is damaged: it is not the software bill of materials #{writer} wrote"
    end

    private_class_method def self.sha256(file)
      file.fetch("checksums").find { |sum| sum.fetch("algorithm") == "SHA256" }.to_h.fetch("checksumValue")
    end

    # The components under a license Outfit rules "opt-in only", each a
    # Component, in the bill's order.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   sbom.opt_in_only.join(" and ") # => "libfuse (LGPL-2.1-only) and libxcrypt (LGPL-2.1-or-later)"
    #--
    # SPDX-SnippetEnd
    #++
    def opt_in_only
      held = packages.reject { |package| package.fetch("SPDXID").end_with?(SOURCE) || tool_only?(package) }
      held.map { |package| component(package) }.select { |component| LicensePolicy.ruling(component.license) == :opt_in_only }
    end

    # Whether the bill is an opt-in runtime's, or refers to that of an
    # opt-in ruby of Outfit's.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   sbom.opt_in? # => true
    #--
    # SPDX-SnippetEnd
    #++
    def opt_in?
      @bills.any? { |bill| bill.fetch(:name).match?(OPT_IN) }
    end

    # The components, the published source of one among them, that Outfit
    # doesn't rule "both", so that no app of a project that hasn't opted in
    # may hold them: each it rules "opt-in only", and each under a license
    # it has no ruling on. A tool that only makes an app isn't among them
    # (#tool_files).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   sbom.not_for_every_app.map(&:to_s) # => ["libfuse (LGPL-2.1-only)", "libfuse's source code (LGPL-2.1-only)"]
    #--
    # SPDX-SnippetEnd
    #++
    def not_for_every_app
      described = relationships("DESCRIBES").map(&:last)
      held = packages.reject { |package| described.include?(package.fetch("SPDXID")) || tool_only?(package) }
      held.map { |package| component(package) }.reject { |component| LicensePolicy.ruling(component.license) == :both }
    end

    # The SHA-256 of each file of a tool that only makes an app, which no
    # app of a project that hasn't opted in may hold.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   sbom.tool_files.size # => 1
    #--
    # SPDX-SnippetEnd
    #++
    def tool_files
      tools = packages.select { |package| tool_only?(package) }.map { |package| package.fetch("SPDXID") }
      held = relationships("CONTAINS").select { |from, _| tools.include?(from) }.map(&:last)
      @bills.flat_map { |bill| bill.fetch(:files).values_at(*held).compact }
    end

    private def packages
      @bills.flat_map { |bill| bill.fetch(:packages) }
    end

    # Each relationship of +type+, as the SPDX identifiers it goes from and
    # to.
    private def relationships(type)
      found = @bills.flat_map { |bill| bill.fetch(:relationships) }.select { |kind, _, _| kind == type }
      found.map { |_, from, to| [from, to] }
    end

    private def component(package)
      Component.new(name: package.fetch("name").sub(/,.*/, ""), license: package.fetch("licenseConcluded"))
    end

    private def tool_only?(package)
      package.fetch("comment", "").include?(TOOL_ONLY)
    end
  end
end
