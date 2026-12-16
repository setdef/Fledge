#!/bin/sh

# Moves GDK-PixBuf's typelib out of the folder where libgirepository
# looks for typelibs, which pkg-config gives as gobject-introspection's
# typelibdir, into DIR, so that only GI_TYPELIB_PATH=DIR leads to it:
# test/integration/typelib_test.rb needs a computer that has the library
# and lacks its typelib. Ubuntu's typelibdir and Alpine's differ, and
# pkg-config gives each.
#
#   hide-typelib.sh DIR

set -eu
dir=${1:?usage: hide-typelib.sh DIR}
typelibdir=$(pkg-config --variable=typelibdir gobject-introspection-1.0)
mkdir -p "$dir"
mv "$typelibdir/GdkPixbuf-2.0.typelib" "$dir/"
