#!/bin/sh
# The C or C++ compiler of a gem's build for another platform on macOS or
# Linux: llvm-mingw's clang, in the place of the compiler that a build on the
# platform runs. Fledge::NativeBuild::ToolScripts writes the lines before
# this one, which define start, the command that starts clang for the
# platform, and set TRIPLE, LIBRARIES, UNWANTED, and SEPARATOR, which is
# between two folders of LIBRARY_PATH.

# mini_portile2 takes the name of the target from -v, and other builds from
# -dumpmachine. Clang gives Windows as x86_64-w64-windows-gnu, which the
# configure scripts of SQLite and others refuse.
if [ $# -eq 1 ]; then
  case $1 in
  -dumpmachine)
    echo "$TRIPLE"
    exit
    ;;
  -v)
    start -v 2>&1 | sed "s/^Target: .*/Target: $TRIPLE/" >&2
    exit
    ;;
  esac
fi

for word; do
  shift
  [ -n "$UNWANTED" ] && [ "$word" = "$UNWANTED" ] || set -- "$@" "$word"
done

# A compiler for another system than its own ignores LIBRARY_PATH, in which
# mini_portile2 names the library it built.
folders=${LIBRARY_PATH:+$LIBRARY_PATH$SEPARATOR}
while [ -n "$folders" ]; do
  folder=${folders%%"$SEPARATOR"*}
  folders=${folders#*"$SEPARATOR"}
  [ -z "$folder" ] || set -- "$@" "-L$folder"
done
[ -z "$LIBRARIES" ] || set -- "$@" "-L$LIBRARIES"

# The warnings are off because rbconfig.rb records GCC's flags, and mkmf's
# checks of a flag make an error of each warning. A link leaves out debugging
# information, in which every file that was compiled is named by its path.
start -Wno-unknown-warning-option -Wno-dll-attribute-on-redeclaration -Wno-unused-command-line-argument \
  -Wl,--strip-debug "$@"
