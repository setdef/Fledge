# frozen_string_literal: true

require_relative "../entry"

module Fledge
  class MacSigning
    class LooseLink < Data.define(:path, :target) # :nodoc:
      # Every Mac has the same in these, so codesign lets a link by a whole path
      # lead inside them.
      SHARED = %w[/System/ /Library/].freeze

      def self.all(bundle, shared: SHARED)
        names = Dir.glob("**/*", File::FNM_DOTMATCH, base: bundle).select { |name| File.symlink?(File.join(bundle, name)) }
        links = names.to_h { |name| [name, File.readlink(File.join(bundle, name))] }
        links.select { |name, target| File.absolute_path?(target) ? !shared?(target, shared) : Entry.leads_out?(bundle, name) }
          .map { |name, target| new(path: File.join(bundle, name), target:) }
      end

      # A link by a whole path to anything else leads to another place on
      # somebody else's Mac, even to a file of the bundle on this one.
      private_class_method def self.shared?(target, shared)
        File.realpath(target).start_with?(*shared)
      rescue SystemCallError
        false
      end
    end
  end
end
