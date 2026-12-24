# frozen_string_literal: true

class LicenseAudit
  # Where an app for a phone holds a file of Outfit's ruby, which its build
  # puts elsewhere than the runtime has it: Gradle packs a native library of
  # OutfittedRuby.aar into the APK's lib/ABI/, and an iOS app's build phase
  # makes a framework of each library a slice's outfit.links lists. Every other file,
  # and every file of a desktop's runtime, keeps its path.
  class PhoneApp
    NATIVE_LIBRARY = %r{\AOutfittedRuby\.aar!jni/}
    XCFRAMEWORK = "OutfittedRuby.xcframework"
    SLICE = %r{\A#{Regexp.escape(XCFRAMEWORK)}/[^/]+/}

    # The app made from the runtime at +tree+.
    def initialize(tree)
      @tree = tree
    end

    # The paths in the app of the files at +paths+ in the runtime, each once:
    # an iOS app holds one slice.
    def paths(paths) = paths.map { |path| path(path) }.uniq

    private def path(path)
      return path.sub(NATIVE_LIBRARY, "lib/") if path.match?(NATIVE_LIBRARY)

      frameworks.fetch(path) { path.sub(SLICE, "") }
    end

    # The path in the app of each framework, by the path in the runtime of
    # the library it is made of: each line of a slice's outfit.links names
    # a framework and the path of its library, but for Ruby's own, which
    # the app embeds as it is.
    private def frameworks
      @frameworks ||= Dir.glob("#{XCFRAMEWORK}/*/outfit.links", base: @tree).flat_map do |list|
        File.readlines(File.join(@tree, list), chomp: true).filter_map do |line|
          name, path = line.split("\t", 2)
          ["#{File.dirname(list)}/#{path}", framework(name)] if path && name != "OutfittedRuby"
        end
      end.to_h
    end

    private def framework(name) = "Frameworks/#{name}.framework/#{name}"
  end
end
