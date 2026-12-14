#!/usr/bin/env bash
# In manylinux_2_28 (glibc 2.28): follow BUILD.txt with the runtime only.
set -eux
R=$(echo /w/u-optin/*/)
R=${R%/}
cd "$R/notices/sources/fledge-programs"
cat BUILD.txt
ls
ARCH=$(dirname "$(dirname "$(ls -d "$R"/include/ruby-*/*/ruby/config.h)")")
LIBRUBY=$(basename "$(ls "$R"/lib/libruby.so.*.* 2>/dev/null | head -1 || true)")
[ -n "$LIBRUBY" ] || LIBRUBY=$(ls "$R"/lib | grep -E '^libruby\.so\.' | head -1)
echo "ARCH=$ARCH LIBRUBY=$LIBRUBY"
ls "$R/lib" | grep ruby
RUBY=$R
compile=$(grep -E '^  cc -std' BUILD.txt | sed 's/^  //')
launcher_link=$(grep -E '^  launcher:' BUILD.txt | sed 's/^  launcher:  //')
ruby_link=$(grep -E '^  bin/ruby:' BUILD.txt | sed 's/^  bin\/ruby:  //')
mkdir -p /tmp/out/obj/l /tmp/out/obj/r /tmp/out/bin
for kind in l r; do
  if [ $kind = l ]; then FLAGS="-DFLEDGE_LIBRUBY=\\\"$LIBRUBY\\\""; files="unix loaded_ruby scrub config bundler locale linux"
  else FLAGS=""; files="ruby_main relaunch config locale linux"; fi
  for f in $files; do
    c=${compile//FILE.o/\$OUT}
    c=${c//FILE/launcher\/$f.c}
    c=${c//ARCH/\"$ARCH\"}
    c=${c//RUBY\/include/\"$RUBY\"/include}
    c=${c//FLAGS/$FLAGS}
    OUT=/tmp/out/obj/$kind/$f.o
    eval "$c"
  done
done
echo COMPILED
cd /tmp/out/obj/l
eval "${launcher_link/-o launcher/-o /tmp/out/launcher}"
cd /tmp/out/obj/r
l=${ruby_link//\$ORIGIN/\'\$ORIGIN\'}
l=${l//-LRUBY/-L$R}
l=${l//-Wl,-rpath-link,RUBY/-Wl,-rpath-link,$R}
eval "${l/-o bin\/ruby/-o /tmp/out/bin/ruby}"
echo "RUNPATH literal:"; readelf -d /tmp/out/bin/ruby | grep -i -E "runpath|rpath" || echo NONE
strip --strip-unneeded /tmp/out/launcher /tmp/out/bin/ruby
cp /tmp/out/bin/ruby "$R/bin/ruby"
"$R/bin/ruby" -e 'puts RUBY_DESCRIPTION; require "openssl"; puts OpenSSL::VERSION'
file /tmp/out/launcher
