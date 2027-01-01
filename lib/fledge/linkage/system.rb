# frozen_string_literal: true

require "yaml"

module Fledge
  class Linkage
    class System # :nodoc:
      LIBRARIES = {
        "linux" => [
          /\A(?:libGL\.so\.1|libICE\.so\.6|libSM\.so\.6|libX11\.so\.6|libXext\.so\.6|libXrender\.so\.1|libanl\.so\.1|libatomic\.so\.1|libc\.so\.6|libdl\.so\.2|libexpat\.so\.1|libgcc_s\.so\.1|libglib-2\.0\.so\.0|libgobject-2\.0\.so\.0|libgthread-2\.0\.so\.0|libm\.so\.6|libnsl\.so\.1|libpthread\.so\.0|libresolv\.so\.2|librt\.so\.1|libstdc\+\+\.so\.6|libutil\.so\.1|libz\.so\.1)\z/,
          /\Ald-linux[-\w.]*\.so\.\d\z/,
        ],
        "linux-musl" => [/\A(?:libc\.so|libc\.musl-(?:x86_64|aarch64)\.so\.1|libz\.so\.1)\z/, /\Ald-musl-(?:x86_64|aarch64)\.so\.1\z/],
        "android" => [
          /\A(?:libEGL|libGLESv1_CM|libGLESv2|libGLESv3|libOpenMAXAL|libOpenSLES|libaaudio|libamidi|libandroid|libbinder_ndk|libc|libcamera2ndk|libdl|libicu|libjnigraphics|liblog|libm|libmediandk|libnativehelper|libnativewindow|libneuralnetworks|libstdc\+\+|libsync|libvulkan|libz)\.so\z/,
        ],
        "darwin" => [%r{\A/usr/lib/[^/]+\.dylib\z}, %r{\A/System/Library/Frameworks/}],
        "windows" => [/\Aapi-ms-win-[a-z0-9-]+\.dll\z/i, /\Acombase\.dll\z/i],
        "windows-arm64" => [/\Aapi-ms-win-[a-z0-9-]+\.dll\z/i, /\Acombase\.dll\z/i],
      }.freeze

      WINDOWS_DLLS = File.join(File.dirname(__FILE__), "windows.yml")

      DLLS = YAML.load_file(WINDOWS_DLLS).transform_values { |names| Set.new(names) }.freeze

      def initialize(name)
        @libraries = LIBRARIES.fetch(name)
        @dlls = DLLS.fetch(name, Set.new)
      end

      def provides?(library)
        @dlls.include?(library.downcase) || @libraries.any? { |pattern| pattern.match?(library) }
      end
    end
  end
end
