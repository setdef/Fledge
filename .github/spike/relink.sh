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
