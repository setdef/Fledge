# frozen_string_literal: true

require "fileutils"
require_relative "../license_audit"

class RuntimeBuilder
  # The archive of the ruby of Outfit's a runtime takes (ADR 110), the one
  # RuntimeBuilder#outfit_pin lists, which a recipe unpacks into the
  # runtime it builds: Outfit's files where LicenseAudit::OutfitRuby
  # looks for them, with Fledge's RubyGems defaults added. No file of
  # Outfit's changes, so that the license audit leaves each of them to
  # Outfit's.
  class OutfitArchive
    # The archive +builder+'s runtime takes.
    def initialize(builder)
      @builder = builder
    end

    # Unpacks the ruby into the folder +folder+ of the runtime at
    # +stage+ (LicenseAudit::OutfitRuby.app_path): the runtime's own
    # folder, or <tt>ruby/</tt> in a Windows runtime. Each folder +library+
    # (a glob in the ruby's folder, <tt>lib/ruby</tt> by default) matches
    # is a Ruby library, which gets Fledge's RubyGems defaults: an iOS
    # ruby holds one in each slice of its XCFramework.
    def unpack(stage, folder: "", library: File.join("lib", "ruby"))
      ruby = File.join(stage, folder)
      extract(ruby)
      place(ruby, stage, folder)
      libraries = Dir.glob(File.join(ruby, library))
      raise "Outfit's ruby holds no Ruby library at #{library}" if libraries.empty?

      libraries.each { |each| @builder.install_rubygems_defaults(each) }
    end

    # tar reads the archive from its own folder, as Parity#unpack_reference
    # does, since the GNU tar on Windows' PATH reads C: in an archive's
    # path as the name of a remote host.
    private def extract(ruby)
      archive = @builder.fetch_pin(@builder.outfit_pin)
      FileUtils.mkdir_p(ruby)
      @builder.run("tar", "-xzf", File.basename(archive), "-C", File.expand_path(ruby), "--strip-components=1", "--no-same-owner",
        chdir: File.dirname(archive))
    end

    # Moves what a runtime keeps elsewhere than in the ruby's folder: the
    # notices, the SBOM, and the sources beside them, one by one, since
    # the runtime's notices/ holds the folder they go to, and the ruby's
    # description.
    private def place(ruby, stage, folder)
      notices = Dir.children(File.join(ruby, "notices")).map { |name| "notices/#{name}" }
      [*notices, Fledge::RuntimeContents::DESCRIPTION].each do |path|
        from = File.join(ruby, path)
        to = File.join(stage, LicenseAudit::OutfitRuby.app_path(path, folder:))
        next if from == to

        FileUtils.mkdir_p(File.dirname(to))
        FileUtils.mv(from, to)
      end
      FileUtils.rm_rf(File.join(ruby, "notices")) unless folder.empty?
    end
  end
end
