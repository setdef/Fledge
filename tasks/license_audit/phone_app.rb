# frozen_string_literal: true

require_relative "../../lib/fledge/mobile_project/ios_ruby_extensions"

class LicenseAudit
  # Where an app for a phone holds a file of Outfit's ruby, which its build
  # puts elsewhere than the runtime has it: Gradle packs a native library of
  # OutfittedRuby.aar into the APK's lib/ABI/, and fledge ios project makes a
  # framework of each library a slice's outfit.links lists. Every other file,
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
    # the library it is made of.
    private def frameworks
      @frameworks ||= begin
        runtime = File.join(@tree, XCFRAMEWORK)
        listed = Fledge::MobileProject::IOSRubyExtensions.new(runtime, indexes: runtime).frameworks
        listed.flat_map { |name, files| files.values.map { |file| [file.delete_prefix("#{@tree}/"), framework(name)] } }.to_h
      end
    end

    private def framework(name) = "#{Fledge::MobileProject::IOSFrameworks::FOLDER}/#{name}.framework/#{name}"
  end
end
