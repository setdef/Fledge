#!/bin/sh

# A temporary folder in memory for the tests, when /dev/shm can hold them.
#
#   shm-tmpdir.sh
#
# Prints the path of a new folder in /dev/shm and exits 0 when /dev/shm is
# mounted without noexec and has at least 5 GiB free. Otherwise prints
# nothing on standard output, says on standard error why, and exits 1, so
# that the step leaves TMPDIR on disk. The tests build apps and run them
# from their temporary folder, which a noexec mount refuses, and on a
# build machine's Linux node their temporary files peaked at 3.74 GB, so
# a /dev/shm too small for that fails a test with "No space left on
# device" where a disk would not. GitHub documents neither the size nor
# the mount options of /dev/shm on its runners, so the step asks each
# time it runs.
#
# SHM_DIR and SHM_NEEDED_KB replace /dev/shm and its 5 GiB (in KiB), for
# the test of this script.
#
# This is POSIX sh on purpose: nothing here may need Ruby.

set -u

dir=${SHM_DIR:-/dev/shm}
needed_kb=${SHM_NEEDED_KB:-5242880}

# Says why this script leaves the temporary folder on disk.
refuse() {
  echo "shm-tmpdir.sh: leaving TMPDIR on disk, since $1" >&2
  exit 1
}

[ -d "$dir" ] || refuse "$dir is not a folder"

options=$(findmnt --noheadings --output OPTIONS --target "$dir" 2>/dev/null) ||
  refuse "findmnt did not say how $dir is mounted"
case ",$options," in
  *,noexec,*) refuse "$dir is mounted noexec, and the tests run the apps they build from their temporary folder" ;;
esac

free_kb=$(df -Pk "$dir" 2>/dev/null | awk 'NR == 2 { print $4 }')
case $free_kb in
  '' | *[!0-9]*) refuse "df did not say how much room $dir has" ;;
esac
[ "$free_kb" -ge "$needed_kb" ] ||
  refuse "$dir has $free_kb KiB free, and the tests need $needed_kb KiB"

folder=$(mktemp -d "$dir/fledge-tests.XXXXXX" 2>/dev/null) ||
  refuse "a folder could not be made in $dir"
echo "shm-tmpdir.sh: the tests' temporary folder is $folder ($free_kb KiB free, mounted $options)" >&2
echo "$folder"
