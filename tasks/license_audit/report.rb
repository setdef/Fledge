# frozen_string_literal: true

class LicenseAudit
  # What the audit found: the components present, which file each
  # component owns, what each compiled file links and has compiled in,
  # every violation, and the bytes of each file the audit read from
  # inside an archive (LicenseAudit#bytes), by its ARCHIVE!ENTRY name;
  # +opt_in+ says whether the tree is its platform's opt-in runtime;
  # +outfit+ is the OutfitRuby the tree holds, and +vouched+ each
  # of its files the audit left to Outfit's, with Outfit's SPDX id.
  class Report < Data.define(:platform, :opt_in, :tree, :components, :owners, :binaries, :links, :embeds, :violations, :archived,
    :outfit, :vouched)
    # The bytes of the file at +path+ in the tree, or of the archive
    # entry it names.
    def bytes(path)
      archived.fetch(path) { File.binread(File.join(tree, path)) }
    end

    def symlink?(path)
      !archived.key?(path) && File.symlink?(File.join(tree, path))
    end

    def owned(component)
      owners.select { |_path, owner| owner.equal?(component) }.keys.sort
    end

    def embedded_in(component)
      embeds.select { |_path, ids| ids.include?(component.id) }.keys.sort
    end

    # The path of each file of Outfit's that a file of Fledge's loads, by
    # its SPDX id in Outfit's SBOM.
    def loads
      paths = links.values.flat_map(&:values).grep(String).uniq.select { |path| vouched[path] }
      paths.to_h { |path| [vouched.fetch(path).delete_prefix("#{OutfitRuby::DOCUMENT}:"), path] }
    end

    def present
      components.select { |component| !owned(component).empty? || !embedded_in(component).empty? }
    end
  end
end
