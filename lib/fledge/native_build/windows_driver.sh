#!/bin/sh
# The C or C++ compiler of a gem's build for Windows on macOS or Linux:
# llvm-mingw's clang, in the place of the compiler that a build on Windows
# runs, GCC on x64 and Clang on ARM64. Fledge::NativeBuild::WindowsTools
# writes the lines that set COMPILER, TRIPLE, DLLS, and SEPARATOR, which is
# between two folders of LIBRARY_PATH, before this one.

# mini_portile2 takes the name of the target from -v, and other builds from
# -dumpmachine. Clang gives x86_64-w64-windows-gnu, which the configure
# scripts of SQLite and others refuse.
if [ $# -eq 1 ]; then
  case $1 in
  -dumpmachine)
    echo "$TRIPLE"
    exit
    ;;
  -v)
    "$COMPILER" -v 2>&1 | sed "s/^Target: .*/Target: $TRIPLE/" >&2
    exit
    ;;
  esac
fi

# lld has no such option, which rbconfig.rb records for GCC's linker, and
# which does nothing to a Windows program.
for word; do
  shift
  [ "$word" = -Wl,--no-as-needed ] || set -- "$@" "$word"
done

# A compiler for another system than its own ignores LIBRARY_PATH, in which
# mini_portile2 names the library it built. DLLS is the folder of the DLLs
# the app contains, which a link takes before llvm-mingw's static libraries.
folders=${LIBRARY_PATH:+$LIBRARY_PATH$SEPARATOR}
while [ -n "$folders" ]; do
  folder=${folders%%"$SEPARATOR"*}
  folders=${folders#*"$SEPARATOR"}
  [ -z "$folder" ] || set -- "$@" "-L$folder"
done
set -- "$@" "-L$DLLS"

# The warnings are off because rbconfig.rb records GCC's flags, and mkmf's
# checks of a flag make an error of each warning. A link leaves out debugging
# information, in which every file that was compiled is named by its path.
exec "$COMPILER" -Wno-unknown-warning-option -Wno-dll-attribute-on-redeclaration -Wno-unused-command-line-argument \
  -Wl,--strip-debug "$@"
