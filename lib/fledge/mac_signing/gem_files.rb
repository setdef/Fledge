# frozen_string_literal: true

require_relative "../binary"
require_relative "../gem_package"
require_relative "../gem_rewrite"

module Fledge
  class MacSigning
    class GemFiles # :nodoc:
      # Where RubyGems keeps the .gem file of each gem that it installed.
      CACHES = "{,ruby/}lib/ruby/gems/*/cache/*.gem"

      # The same, from the folder that has the app, a folder or a bundle.
      IN_APPS = "{*,*.app/Contents/Resources}/#{CACHES}".freeze

      def self.signs?(path)
        File.fnmatch?(IN_APPS, path, File::FNM_PATHNAME | File::FNM_EXTGLOB)
      end

      def initialize(folder, work:)
        @gems = Dir.glob(CACHES, base: folder).sort.map { |path| GemFile.new(File.join(folder, path)) }.select(&:code?)
        @gems.each { |gem| gem.place(work) }
      end

      def write
        written = @gems.select(&:write)
        written.select(&:author_signed?).map(&:to_s)
      end
    end

    class GemFile # :nodoc:
      # The file where codesign keeps what a bundle's signature seals, beside
      # the signature in the bundle's program.
      SEAL = "_CodeSignature/CodeResources"

      def initialize(path)
        @path = path
        @package = GemPackage.new(path)
        @folder = File.join(File.dirname(path, 2), "gems", full_name)
      end

      def to_s
        "#{@package.spec.name} #{@package.spec.version}"
      end

      def code?
        !code.empty?
      end

      def author_signed?
        rewrite.signed?
      end

      # A gem whose files the build didn't change is signed once, where it is
      # installed, so that gem pristine puts back the same bytes: two signatures
      # of one file differ in their times. Another, such as one that lost run
      # paths, is signed as its author packed it, in +work+.
      def place(work)
        return if contents.all? { |path, content| held(path) == content }

        @folder = @package.on_disk(File.join(work, full_name))
      end

      def write
        signed = [*code, *contents.keys.grep(/#{SEAL}\z/o)].to_h { |path| [path, held(path).to_s] }
        changed = signed.reject { |path, content| content == contents[path] }
        return false if changed.empty?

        rewrite.write(changed, added: seals)
        true
      end

      private def full_name
        @package.spec.full_name
      end

      private def rewrite
        @rewrite ||= GemRewrite.new(@path)
      end

      private def contents
        @package.contents
      end

      private def code
        @code ||= contents.select { |_, content| Binary.format_of(content.byteslice(0, 8).to_s) == :macho }.keys
      end

      private def held(path)
        full = File.join(@folder, path)
        File.binread(full) if File.file?(full)
      end

      # The seals that codesign wrote for the gem's bundles, and not one of a
      # bundle that the gem's build made.
      private def seals
        found = Dir.glob("**/#{SEAL}", File::FNM_DOTMATCH, base: @folder) - contents.keys
        found.select { |path| code.any? { |file| file.start_with?(path.delete_suffix(SEAL)) } }.to_h { |path| [path, held(path).to_s] }
      end
    end
  end
end
