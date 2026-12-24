# frozen_string_literal: true

require_relative "pinned"

class LicenseAudit
  class SourceFolder
    # The source of AppImage's type 2 runtime, and how Fledge built it.
    class AppImageRuntime < Pinned
      private def instructions
        require_relative "../../runtime_builder/appimage_runtime"
        source = pin.fetch("source")
        squashfuse = pins.fetch("squashfuse")
        zlib = pins.fetch("appimage-zlib")
        packages = pins.fetch("alpine-packages")
        small = RuntimeBuilder::AppImageRuntime::SMALL.join(" ")
        <<~BUILD
          tools/appimage-runtime in Fledge's #{platform} runtime is AppImage's
          type 2 runtime, release #{pin.fetch('version')}, as Fledge's tasks/runtime_builder.rb
          (RuntimeBuilder::AppImageRuntime) built it at Fledge commit #{commit}
          from the commit #{pin.fetch('commit')} of
          https://github.com/AppImage/type2-runtime, whose source is
          #{here(File.basename(source.fetch('url')))} in this folder (SHA-256 #{source.fetch('sha256')},
          from #{source.fetch('url')}). fledge build puts it, unchanged, at the
          front of every AppImage it writes.

          It was built in Alpine Linux 3.24 with its packages gcc #{packages.fetch('gcc')},
          musl-dev #{packages.fetch('musl-dev')}, zstd-static #{packages.fetch('zstd-static')}, mimalloc2-dev #{packages.fetch('mimalloc2-dev')},
          meson #{packages.fetch('meson')}, and samurai #{packages.fetch('samurai')}, as AppImage's own
          scripts/common/install-dependencies.sh and scripts/build-runtime.sh
          build it, from these, each checked by its SHA-256:

            zlib #{zlib.fetch('version')}, #{zlib.fetch('url')} (#{zlib.fetch('sha256')})
            libfuse #{pins.fetch('libfuse').fetch('version')}, ../libfuse/
            squashfuse #{squashfuse.fetch('version')}, #{squashfuse.fetch('url')} (#{squashfuse.fetch('sha256')})

          with PREFIX a folder of the build's own, and TYPE2 the folder this
          folder's archive unpacks into:

            (zlib)        ./configure --static --prefix=PREFIX && make && make install
            (libfuse)     meson setup build --prefix=PREFIX --libdir=lib #{RuntimeBuilder::AppImageRuntime::LIBFUSE_OPTIONS.join(' ')}
                          ninja -C build install
            (squashfuse)  PKG_CONFIG_PATH=PREFIX/lib/pkgconfig ./configure --prefix=PREFIX
                            --with-zlib=PREFIX #{RuntimeBuilder::AppImageRuntime::SQUASHFUSE_OPTIONS.join(' ')}
                            CFLAGS="#{small}" LDFLAGS=-static
                          make && make install && cp *.h PREFIX/include/squashfuse/
            (runtime)     in TYPE2/src/runtime, with its version file naming the commit:
                          make runtime CC="cc -IPREFIX/include -IPREFIX/include/squashfuse -IPREFIX/include/fuse3 -LPREFIX/lib"
                          strip --strip-debug --strip-unneeded runtime
                          and the bytes AI\\x02 written at offset #{RuntimeBuilder::AppImageRuntime::MAGIC_OFFSET}, as build-runtime.sh writes them

          libfuse is built as its authors released it, without
          TYPE2/patches/libfuse/mount.c.diff, which AppImage's scripts apply to
          the libfuse they build, and which does not apply to libfuse #{pins.fetch('libfuse').fetch('version')}.

          libfuse is under the GNU Lesser General Public License, version 2.1, and
          is linked into this program. To replace it, build libfuse (modified or
          not) as above, link the runtime against it the same way, and put the
          program at the front of the app's AppImage in place of this one (or into
          tools/appimage-runtime, before fledge build runs).
        BUILD
      end
    end
  end
end
