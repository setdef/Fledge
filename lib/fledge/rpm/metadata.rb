# frozen_string_literal: true

require_relative "../linux_package"
require_relative "header"
require_relative "payload"
require_relative "relation"

module Fledge
  module Rpm
    # What an .rpm says of itself and of its files: its main header. The
    # numbers are those of rpm's tags (rpm's include/rpm/rpmtag.h).
    class Metadata < Data.define(:identity, :layout, :architecture, :time, :needs) # :nodoc:
      # The first package of a version. A project builds a new version for
      # each change, so it never comes to a second.
      RELEASE = "1"

      # rpm's number for SHA-256, and its mark for a license's file.
      SHA256 = 8
      LICENSE = 1 << 7

      # rpm, to the script of a console app's package
      # (LinuxPackage::Guard::Manager). rpm gives a %pre the number of
      # packages of the name that there will be.
      RPM = LinuxPackage::Guard::Manager.new(replacing: '"$1" -gt 1', publisher_of: "rpm -q --qf '%|VENDOR?{%{VENDOR}}:{}|'",
        remove: "dnf remove", root: "")

      # The user and group that own the package's files.
      ROOT = "root"

      # The folder that Fedora's packages put their licenses in, each in a
      # folder of its name.
      LICENSES = "usr/share/licenses"

      # The package's name, version, and release.
      def label
        "#{layout.package}-#{version}"
      end

      # The header of a package whose files are +files+, in the +payload+
      # that has them, whose compressed bytes have the SHA-256 +digest+.
      def header(files, payload, digest:)
        header = Header.new(63)
        about(header)
        related(header, provided, name: 1047, flags: 1112, version: 1113)
        related(header, [*features, *shell, *needs], name: 1049, flags: 1048, version: 1050)
        guard(header)
        contents(header, files, payload)
        places(header, files)
        header.string(1124, "cpio")
        header.string(1125, "gzip")
        header.string(1126, "6")
        header.strings(5092, [digest])
        header.integers(5093, [SHA256])
        header.to_s
      end

      private def version
        "#{LinuxPackage.version(identity.version)}-#{RELEASE}"
      end

      # What rpm and dnf tell a person of the package.
      private def about(header)
        summary = LinuxPackage.line(identity.description || identity.name)
        header.strings(100, ["C"])
        header.string(1000, layout.package)
        header.string(1001, LinuxPackage.version(identity.version))
        header.string(1002, RELEASE)
        header.translated(1004, summary)
        header.translated(1005, identity.long_description&.strip || summary)
        header.integers(1006, [time])
        { 1011 => identity.publisher, 1014 => identity.license, 1020 => identity.homepage }.each do |tag, text|
          header.string(tag, LinuxPackage.line(text)) if text
        end
        header.string(1021, "linux")
        header.string(1022, architecture)
        # A package that names no source package is one, to rpm.
        header.string(1044, "#{label}.src.rpm")
        header.string(5062, "utf-8")
      end

      # What the package is to others: its name, alone and for its
      # processor, whose name rpm writes with a hyphen here.
      private def provided
        equal = Relation::COMPARISONS.fetch("=")
        [layout.package, "#{layout.package}(#{architecture.tr('_', '-')})"].map { |name| Relation.new(name:, flags: equal, version:) }
      end

      # The features that rpm needs to read the package.
      private def features
        [
          Relation.feature("CompressedFileNames", "3.0.4-1"),
          Relation.feature("FileDigests", "4.6.0-1"),
          Relation.feature("PayloadFilesHavePrefix", "4.0-1"),
          (Relation.feature("TildeInVersions", "4.10.0-1") if version.include?("~")),
          (Relation.feature("RichDependencies", "4.12.0-1") if needs.any?(&:choice?)),
        ].compact
      end

      # The shell that runs the package's script (#guard).
      private def shell
        layout.commands.empty? ? [] : [Relation.new(name: LinuxPackage::Guard::SHELL, flags: Relation::SCRIPT)]
      end

      private def related(header, relations, name:, flags:, version:)
        header.strings(name, relations.map(&:name))
        header.integers(flags, relations.map(&:flags))
        header.strings(version, relations.map(&:version))
      end

      # The script of a console app's package that rpm runs before it
      # unpacks the package. rpm by itself refuses only a file that another
      # package has, and replaces one that no package has without a word.
      private def guard(header)
        script = layout.guard(RPM)
        return unless script

        header.string(1023, script.to_s)
        header.string(1085, LinuxPackage::Guard::SHELL)
      end

      # The size, mode, digest, and the rest of each file.
      private def contents(header, files, payload)
        sizes = files.map { |file| (file.type == :symlink) ? file.link.bytesize : file.size }
        header.integers(1009, [sizes.sum])
        header.integers(1028, sizes)
        header.shorts(1030, files.map { |file| Payload.mode(file) })
        header.integers(1034, files.map(&:time))
        header.strings(1035, files.map { |file| payload.digests.fetch(file.name, "") })
        header.strings(1036, files.map(&:link))
        header.integers(1037, files.map { |file| license?(file) ? LICENSE : 0 })
        header.integers(5011, [SHA256])
      end

      # Who owns each file, and what else rpm keeps of one that this package
      # has nothing to say of: a device, a number that no other file has, a
      # language, and that rpm --verify checks all of it.
      private def places(header, files)
        every = -> (value) { files.map { value } }
        header.shorts(1033, every.call(0))
        header.strings(1039, every.call(ROOT))
        header.strings(1040, every.call(ROOT))
        header.integers(1045, every.call(0xFFFFFFFF))
        header.integers(1095, every.call(1))
        header.integers(1096, files.each_index.map { |index| index + 1 })
        header.strings(1097, every.call(""))
        paths(header, files.map { |file| File.split(file.name.delete_prefix(".")) })
      end

      # The path of each file: its name, and which of the folders it is in.
      private def paths(header, paths)
        folders = paths.map { |folder, _| "#{folder}/" }
        numbers = folders.uniq.each_with_index.to_h
        header.integers(1116, numbers.values_at(*folders).compact)
        header.strings(1117, paths.map(&:last))
        header.strings(1118, numbers.keys)
      end

      private def license?(file)
        file.type == :file && file.name.start_with?("./#{LICENSES}/")
      end
    end
  end
end
