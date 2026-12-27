# frozen_string_literal: true

require "digest"
require "tmpdir"
require_relative "linux_package"
require_relative "repeatable_tar_gz"
require_relative "rpm/header"
require_relative "rpm/metadata"
require_relative "rpm/needs"
require_relative "rpm/payload"

module Fledge
  module Rpm # :nodoc:
    ARCHITECTURES = { "x86_64-linux" => "x86_64", "aarch64-linux" => "aarch64" }.freeze

    def self.write(identity:, folder:, platform:, to:, glibc:, system_libraries: [], system_typelibs: [], rpm_depends: [], license: nil, known: nil,
      log: nil, time: RepeatableTarGz::TIME, layout: LinuxPackage::Desktop.new(identity:)
    )
      Dir.mktmpdir("fledge-rpm") do |work|
        tree = LinuxPackage::Tree.new(work, time:)
        tree.app(folder, known, layout)
        tree.file("#{Metadata::LICENSES}/#{layout.package}/LICENSE", license) if license
        files = installed(tree)
        path = File.join(work, "payload")
        payload = Payload.write(path, files, time:)
        needs = Needs.new(glibc:, libraries: system_libraries, typelibs: system_typelibs, packages: rpm_depends, folder:, cpu: platform.cpu)
        needs.warn(log)
        metadata = Metadata.new(identity:, layout:, architecture: ARCHITECTURES.fetch(platform.name), time:, needs: needs.to_a)
        join(to, metadata.header(files, payload, digest: Digest::SHA256.file(path).hexdigest), path, name: metadata.label, archive: payload.size)
      end
      to
    end

    # The folders that Fedora's and Red Hat's +filesystem+ package has,
    # which every other package leaves to it.
    SHARED = %w[. ./usr ./usr/bin ./usr/lib ./usr/share ./usr/share/applications ./usr/share/icons ./usr/share/licenses].freeze

    # What the package installs of +tree+, in the order of the paths, which
    # rpm looks one up by. It holds each folder that no other package is sure
    # to have, the icon theme's among them, so that removing the package
    # leaves none: rpm lets packages share a folder.
    private_class_method def self.installed(tree) # :nodoc:
      tree.members.reject { |member| SHARED.include?(member.name) }.sort_by { |member| member.name.b }
    end

    # Writes the package: the lead, by which rpm and file(1) know the file,
    # the digests of the rest, +header+, and the payload at +path+ (rpm's
    # docs/manual/format_v4.md).
    private_class_method def self.join(to, header, path, name:, archive:) # :nodoc:
      signature = signature(header, path, archive)
      lead = [0xEDABEEDB, 3, 0, 0, 1, name.byteslice(0, 65), 1, 5].pack("NCCnna66nnx16")
      File.open(to, "wb") do |io|
        io.write(lead, signature, "\0" * (-signature.bytesize % 8), header)
        IO.copy_stream(path, io)
      end
    end

    # The header that holds the digests of the rest, and where +rpmsign+
    # puts a signature.
    private_class_method def self.signature(header, path, archive) # :nodoc:
      whole = Digest::MD5.new.update(header).file(path)
      signature = Header.new(62)
      signature.string(269, Digest::SHA1.hexdigest(header))
      signature.string(273, Digest::SHA256.hexdigest(header))
      signature.integers(1000, [header.bytesize + File.size(path)])
      signature.binary(1004, whole.digest)
      signature.integers(1007, [archive])
      signature.to_s
    end
  end
end
