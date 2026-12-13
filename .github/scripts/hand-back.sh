#!/bin/sh

# Hands back what a container wrote in the folders it mounted from the
# runner, whoever inside the container wrote it:
#
#   [FLEDGE_OWNER=UID:GID] hand-back.sh PATH...
#
# Docker's root is the computer's root, so whatever a container writes in a
# mounted folder, a folder it makes included, is root's, and the runner's
# next step, which is the account's, cannot write there. FLEDGE_OWNER holds
# the account's UID:GID, and the files go to it. Under rootless podman, and in
# bubblewrap's user namespace, the container's root is the account, so with
# no FLEDGE_OWNER the files go to root, 0:0, and a file that another user of
# the container wrote (apt's _apt, a build that drops privileges) stops being
# a subordinate ID's, which the account cannot write or remove. Passing
# FLEDGE_OWNER there would take the files away, since the account's ID is
# another user's inside the namespace. Run this as the container's last
# command, from a trap on EXIT so that a failed build hands back too.

set -eu

chown -hR "${FLEDGE_OWNER:-0:0}" "$@"
