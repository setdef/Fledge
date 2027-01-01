# frozen_string_literal: true

require_relative "../entry"

module Fledge
  class MacSigning
    class LooseLink < Data.define(:path, :target) # :nodoc:
      # A link by a whole path leads to another place on somebody else's Mac, even
      # when it leads to a file of the bundle on this one.
      def self.all(bundle)
        names = Dir.glob("**/*", File::FNM_DOTMATCH, base: bundle).select { |name| File.symlink?(File.join(bundle, name)) }
        links = names.to_h { |name| [name, File.readlink(File.join(bundle, name))] }
        links.select { |name, target| File.absolute_path?(target) || Entry.leads_out?(bundle, name) }
          .map { |name, target| new(path: File.join(bundle, name), target:) }
      end
    end
  end
end
