#!/bin/sh

# Installs @name@ on macOS or Linux from its releases at
# @releases@
#
# fledge build wrote this script. "sh install.sh --help" says what it does, and
# which options it takes.

# A shell reads as far as the brace that ends the script before it runs any of
# it, so a script that arrives in part does nothing.
{

# The name it is installed under: its command's, or for an app of several
# commands the app's.
name='@name@'
releases='@releases@'
# What each archive's name begins with. The platform follows it.
archives='@archives@'
# The platforms that the developer publishes the app for.
platforms='@platforms@'
# Each command, with the program in the app's folder that it starts.
programs='@programs@'
# The oldest systems that the app runs on. One build can need a newer system,
# which its fledge.cfg then says.
oldest_macos='@macos@'
oldest_musl='@musl@'
oldest_glibc_x86_64='@glibc_x86_64@'
oldest_glibc_aarch64='@glibc_aarch64@'

set -u
[ -z "${ZSH_VERSION-}" ] || emulate sh

# The first line of the uninstall.sh that marks a folder as this script's.
mark=', which install.sh installed from '
origin="$name$mark$releases"

# Whether the folder $1 is a version that the script unpacked, as this script
# and uninstall.sh both tell it: its name ends as a build's does, and it has an
# app's folder, under any name that the app has had, or the file of a run that
# is unpacking it.
# shellcheck disable=SC2016 # It is expanded where it runs.
rules='is_version() {
  [ -d "$1" ] && [ ! -h "$1" ] || return 1
  hex="[0-9a-f]"
  hex=$hex$hex$hex$hex
  hex=$hex$hex$hex
  case ${1##*/} in
    *-$hex | *-$hex-[0-9]*) ;;
    *) return 1 ;;
  esac
  for part in "$1"/*-darwin "$1"/*-linux "$1"/*-linux-musl "$1/.installing"; do
    [ ! -e "$part" ] || return 0
  done
  return 1
}'
eval "$rules"

# What uninstall.sh does with dir, bin, commands, and is_version.
# shellcheck disable=SC2016 # It is expanded where it runs.
removing='for command in $commands; do
  case $(readlink "$bin/$command") in
    "${dir:?}"/*) rm -f "${bin:?}/$command" ;;
  esac
done
for version in "${dir:?}"/*; do
  ! is_version "$version" || rm -rf "${version:?}"
done
rm -f "${dir:?}/uninstall.sh"
rmdir "${dir:?}/bin" "${dir:?}" 2>/dev/null
echo "Removed $name."'

# What to take away again if the script stops: the folder it downloads into,
# the version it has unpacked, unless a command starts it by then, and "yes" for
# an app's folder and its uninstall.sh that weren't there before.
downloads='' unpacked='' made_folder='' made_uninstaller=''
# "yes" when a command started the app before this run, and the folders under
# ~/.local/opt, by name, that have it under a name of an earlier release.
previous='' homes=''
# "yes" from when a command starts the app that this run installs.
switched=''

usage() {
  cat <<END
Installs $name, or upgrades it, from $releases

Usage: install.sh [--version VERSION] [--install-dir FOLDER]

Options:
  --version VERSION     Install this version, such as 1.2.3, and not the newest
  --install-dir FOLDER  Install into FOLDER, with the commands in FOLDER/bin,
                        and not into ~/.local/opt/$name and ~/.local/bin
  -h, --help            Print this help

The script downloads the build for this computer, checks it against the
release's checksum, and unpacks it. It asks nothing, and needs no administrator.
It leaves your shell's settings alone: when your shell doesn't look where the
commands are, it prints a line for you to run.

Options go after "sh -s --":
  curl -fsSL $releases/latest/download/install.sh | sh -s -- --version 1.2.3
END
}

say() {
  printf '%s\n' "$@"
}

# Says why it stops, one line for each word, and ends the script.
stop() {
  say "$@" >&2
  if [ -n "$switched" ]; then
    say "$name $release is installed, in $dir" >&2
  elif [ -n "$previous" ]; then
    say "The $name that you had is still installed." >&2
  else
    say "$name wasn't installed." >&2
  fi
  exit 1
}

misused() {
  say "$1" "The options are --version VERSION, --install-dir FOLDER, and --help." >&2
  exit 2
}

# shellcheck disable=SC2329 # The trap in main runs it.
clean_up() {
  [ -z "$downloads" ] || rm -rf "${downloads:?}"
  # The links that a stopped run had yet to rename.
  for command in $programs; do
    rm -f "${bin:?}/.${command%%=*}.$$"
  done
  if [ -n "$unpacked" ]; then
    rm -f "${unpacked:?}/.installing"
    is_used "$unpacked" || rm -rf "${unpacked:?}"
  fi
  # Another run can have installed the app meanwhile.
  [ -z "$made_uninstaller" ] || has_version "$dir" || rm -f "${dir:?}/uninstall.sh"
  [ -z "$made_folder" ] || rmdir "${dir:?}" 2>/dev/null
}

# Whether a command starts a program in the folder $1.
is_used() {
  for command in $programs; do
    case $(readlink "$bin/${command%%=*}") in
      "$1"/*) return 0 ;;
    esac
  done
  return 1
}

has_version() {
  for version in "$1"/*; do
    ! is_version "$version" || return 0
  done
  return 1
}

# Whether another run, which still goes on, is unpacking the version in $1.
is_unpacking() {
  pid=''
  [ ! -f "$1/.installing" ] || read -r pid <"$1/.installing"
  [ -n "$pid" ] && [ "$pid" != "$$" ] && kill -0 "$pid" 2>/dev/null
}

lower() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

# Sets named to the name that the script installed in the folder $1, and source
# to the address it installed it from, or fails for a folder of anybody else's.
read_receipt() {
  first='' named='' source=''
  [ ! -f "$1/uninstall.sh" ] || read -r first <"$1/uninstall.sh"
  case $first in
    "# "*"$mark"?*)
      named=${first#"# "}
      named=${named%%"$mark"*} source=${first##*"$mark"}
      ;;
    *) return 1 ;;
  esac
}

# Whether the address $1 is that of these releases, which GitHub takes in any
# capitals.
from_here() {
  [ "$(lower "$1")" = "$(lower "$releases")" ]
}

# $1 as one word of a line that a person pastes into a shell.
quoted() {
  case $1 in
    *[!A-Za-z0-9_./+@%:,=-]*) printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")" ;;
    *) printf '%s' "$1" ;;
  esac
}

has() {
  command -v "$1" >/dev/null 2>&1
}

# Whether version $1 is older than $2. Each is numbers between periods.
older() {
  have=$1. need=$2.
  while [ -n "$need" ]; do
    [ "0${have%%.*}" -ge "0${need%%.*}" ] || return 0
    [ "0${have%%.*}" -le "0${need%%.*}" ] || return 1
    have=${have#*.} need=${need#*.}
  done
  return 1
}

# Stops unless version $2 of the system $1 is $3 or newer.
at_least() {
  if older "$2" "$3"; then
    stop "$name needs $1 $3 or newer, and this computer has $1 ${2:-of an unknown version}."
  fi
}

# Sets platform to what a release calls this computer, system to what a person
# does, and version to the version of its macOS, glibc, or musl.
find_platform() {
  processor=$(uname -m)
  case $processor in
    arm64 | aarch64) processor=aarch64 ;;
    x86_64 | amd64) processor=x86_64 ;;
  esac
  kernel=$(uname -s)
  case $kernel in
    Darwin)
      # Rosetta tells a shell that it runs that the processor is Intel's.
      [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" != 1 ] || processor=aarch64
      case $processor in
        aarch64) platform=arm64-darwin system="macOS on Apple silicon" ;;
        *) platform=$processor-darwin system="macOS on an Intel processor" ;;
      esac
      version=$(SYSTEM_VERSION_COMPAT=0 sw_vers -productVersion)
      ;;
    Linux) find_linux ;;
    MINGW* | MSYS* | CYGWIN*)
      stop "This script is for macOS and Linux. On Windows, run this in PowerShell:" \
        "  irm $releases/latest/download/install.ps1 | iex"
      ;;
    *) platform=$processor-$kernel system="$kernel on $processor" ;;
  esac
}

find_linux() {
  # A 64-bit processor can run a system whose programs are 32-bit.
  if [ "$(getconf LONG_BIT 2>/dev/null)" = 32 ]; then
    platform=$processor-linux-32bit system="32-bit Linux"
    return
  fi
  version=$(getconf GNU_LIBC_VERSION 2>/dev/null | sed -n 's/^glibc \([0-9.]*\).*/\1/p')
  [ -n "$version" ] || version=$(ldd --version 2>/dev/null | sed -n '1s/^ldd (.*) \([0-9.]*\)$/\1/p')
  musl=/lib/ld-musl-$processor.so.1
  if [ -n "$version" ]; then
    platform=$processor-linux system="Linux with glibc on $processor"
  elif [ -e "$musl" ]; then
    version=$("$musl" --version 2>&1 | sed -n 's/^Version \([0-9.]*\).*/\1/p')
    platform=$processor-linux-musl system="Linux with musl on $processor"
  else
    platform=$processor-linux-other system="Linux with neither glibc nor musl on $processor"
  fi
}

# Stops unless the developer publishes a build for this computer, and its
# system is new enough.
check_platform() {
  case " $platforms " in
    *" $platform "*) ;;
    *) stop "$name has no build for $system, which this computer has." "It has builds for these platforms: $platforms" ;;
  esac
  case $platform in
    *-darwin) at_least macOS "$version" "$oldest_macos" ;;
    *-musl) at_least musl "$version" "$oldest_musl" ;;
    x86_64-linux) at_least glibc "$version" "$oldest_glibc_x86_64" ;;
    aarch64-linux) at_least glibc "$version" "$oldest_glibc_aarch64" ;;
  esac
}

check_tools() {
  missing=''
  has curl || has wget || missing="$missing, curl or wget"
  has sha256sum || has shasum || missing="$missing, sha256sum or shasum"
  for tool in tar gzip sed grep mktemp readlink; do
    has "$tool" || missing="$missing, $tool"
  done
  [ -z "$missing" ] || stop "This script runs programs that this computer doesn't have: ${missing#, }" \
    "Install them with your system's package manager, and run the script again."
}

# Sets dir to the app's folder, and bin to that of its commands.
find_folders() {
  if [ "$custom" = yes ]; then
    case $dir in
      /*) ;;
      *) dir=$PWD/$dir ;;
    esac
    bin=$dir/bin
  else
    [ -n "${HOME-}" ] || stop "HOME isn't set, so the script can't tell where your folder is. Give it a folder with --install-dir."
    dir=$HOME/.local/opt/$name bin=$HOME/.local/bin
  fi
  settle_folder
}

# Makes dir the folder's real path once there is one, so that a link's target
# can be compared with it.
settle_folder() {
  [ -d "$dir" ] || return 0
  dir=$(cd "$dir" && pwd -P) || stop "The script can't open $dir."
  [ "$custom" = no ] || bin=$dir/bin
}

# The real path of the folder of an app that an earlier release named $1.
home_folder() {
  (cd "$HOME/.local/opt/$1" && pwd -P)
}

# Sets homes. A folder that a person chose with --install-dir isn't named for
# what is in it, so none of those is one.
find_homes() {
  [ "$custom" = no ] || return 0
  for home in "$HOME"/.local/opt/*; do
    if read_receipt "$home" && [ "$named" = "${home##*/}" ] && from_here "$source" &&
      [ "$(home_folder "$named")" != "$dir" ] && has_version "$home"; then
      homes="$homes $named"
    fi
  done
}

# Whether $1 leads into the app's folder, or into one that had it before.
is_ours() {
  case $1 in
    "$dir"/*) return 0 ;;
  esac
  for home in $homes; do
    case $1 in
      "$(home_folder "$home")"/*) return 0 ;;
    esac
  done
  return 1
}

# Stops for the folder $1, whose app came from another address, source.
stop_for_another() {
  stop "$1 has an app that came from $source, and not from $releases." "To remove that one, run: $(removal "$1")" \
    "Then run this script again, or to keep that one, give this one another folder with --install-dir."
}

# Stops where the script would take the place of what it didn't put there, and
# sets previous and homes.
check_folders() {
  if read_receipt "$dir"; then
    from_here "$source" || stop_for_another "$dir"
  elif [ -e "$dir" ] || [ -h "$dir" ]; then
    [ -d "$dir" ] && [ -z "$(ls -A "$dir")" ] || stop "$dir is there already, and this script didn't put it there." \
      "Give the script another folder with --install-dir."
  fi
  find_homes
  for command in $programs; do
    link=$bin/${command%%=*}
    [ -e "$link" ] || [ -h "$link" ] || continue
    target=$(readlink "$link")
    if is_ours "$target"; then
      previous=yes
      continue
    fi
    # A link of the script's leads to folder/version/app/program.
    ! read_receipt "${target%/*/*/*}" || from_here "$source" || stop_for_another "${target%/*/*/*}"
    stop "$link is there already, and this script didn't put it there.${target:+ It leads to $target.}" \
      "Remove it the way it was installed, or give the script another folder with --install-dir."
  done
}

# Downloads $1 to the file $2. Returns 4 when the server has no such file, and
# another failure with the reason in problem. With $3, shows its progress on a
# terminal.
fetch() {
  log=$downloads/log problem=''
  : >"$log"
  if has curl; then
    if [ -n "${3-}" ] && [ -t 2 ]; then
      code=$(get -# -o "$2" -w '%{http_code}' "$1") && return 0
    else
      code=$(get -sS -o "$2" -w '%{http_code}' "$1" 2>"$log") && return 0
    fi
    [ "$code" != 404 ] || return 4
  else
    get_with_wget -O "$2" "$1" 2>"$log"
    status=$?
    if downgraded; then
      problem="The server sends the script on to an address that isn't HTTPS."
      return 1
    fi
    [ "$status" != 0 ] || return 0
    # As GNU's wget, BusyBox's, and Wget2 say it.
    ! grep -q -e 'ERROR 404' -e 'HTTP/[0-9.]* 404' -e 'response 404' "$log" || return 4
  fi
  problem=$(last_line "$log")
  return 1
}

# The last line of the file $1 that isn't blank.
last_line() {
  grep '[^ ]' "$1" | tail -n 1
}

# curl, which gives up on a server that says nothing for a minute, and follows
# no address to another protocol.
get() {
  curl -fL --proto "=${releases%%:*}" --retry 3 --connect-timeout 30 --speed-limit 1 --speed-time 60 "$@"
}

# wget, as get. GNU's tries 20 times unless told otherwise, and BusyBox's once.
# The script reads what it says, so it says it in English, with each answer's
# headers. No wget has an option that refuses a redirect from HTTPS to HTTP, so
# GNU's has a proxy for HTTP that nothing answers, when the releases are at
# HTTPS. BusyBox's uses that proxy for HTTPS too, so it follows such a redirect,
# and the script then takes nothing that came.
get_with_wget() {
  (
    if wget --help 2>&1 | grep -q -e '--tries'; then
      set -- --tries=3 "$@"
      case $releases in
        https:*)
          http_proxy=http://127.0.0.1:1 no_proxy=''
          export http_proxy no_proxy
          ;;
      esac
    fi
    LC_ALL=C exec wget -S -T 60 "$@"
  )
}

# Whether wget was sent from HTTPS releases to an address that isn't HTTPS.
downgraded() {
  case $releases in
    https:*) grep -q -i -e '^ *location: *http:' "$log" ;;
    *) return 1 ;;
  esac
}

# Sets tag to the newest release's, which GitHub redirects to.
find_newest() {
  log=$downloads/log
  if has curl; then
    address=$(get -sSI -o "$downloads/newest" -w '%{url_effective}' "$releases/latest" 2>"$log")
  else
    get_with_wget --spider "$releases/latest" >"$log" 2>&1
    address=$(tr -d '\r' <"$log" | sed -n 's/^ *[Ll]ocation: *\([^ ]*\).*/\1/p' | tail -n 1)
    ! downgraded || address=''
  fi
  case $address in
    */releases/tag/?*) tag=${address##*/releases/tag/} ;;
    *)
      # GitHub sends a repository with no release on to its list of them,
      # which is no failure to tell of.
      problem=''
      [ "${address%/releases}" != "$address" ] || problem=$(last_line "$log")
      stop "The script found no release at $releases/latest${problem:+: $problem}" \
        "If this computer is online, $name may have no release yet."
      ;;
  esac
}

# Sets tag to the release to install, and sum to the SHA-256 that it has for
# the archive.
find_release() {
  archive=$archives-$platform.tar.gz
  if [ -z "$asked" ]; then
    say "Looking for the newest release at $releases/latest" >&2
    find_newest
    set -- "$tag"
  else
    # A release's tag has a v before the version, or doesn't.
    set -- "v${asked#v}" "${asked#v}"
  fi
  for tag in "$@"; do
    # The tag becomes a part of addresses and of a folder's name.
    case $tag in
      *[!A-Za-z0-9._+~%/-]* | *..* | /*) stop "$tag can't be a version of $name." ;;
    esac
    say "Downloading $releases/download/$tag/$archive.sha256" >&2
    fetch "$releases/download/$tag/$archive.sha256" "$downloads/sha256"
    case $? in
      0) break ;;
      4) tag='' ;;
      *) stop "The script couldn't download $releases/download/$tag/$archive.sha256${problem:+: $problem}" ;;
    esac
  done
  if [ -z "$tag" ]; then
    if [ -n "$asked" ]; then
      stop "$name has no release $asked with a build for $system, which this computer has." "Its releases are at $releases"
    fi
    stop "The newest release of $name, $1, has no build for $system, which this computer has." \
      "To install an earlier release, give the script its version with --version. The releases are at $releases"
  fi
  sum=$(sed -n '1s/^\([0-9a-f]\{64\}\) .*/\1/p' "$downloads/sha256")
  [ -n "$sum" ] || stop "What the script got from $releases/download/$tag/$archive.sha256 isn't a checksum." \
    "A proxy or a network's sign-in page may have answered in the release's place."
}

# Whether every command starts this same build already, and the build starts.
is_installed() {
  current=''
  for command in $programs; do
    target=$(readlink "$bin/${command%%=*}") || return 1
    found=${target%"/$archives-$platform/${command#*=}"}
    case $found in
      "$dir/$build" | "$dir/$build"-*) ;;
      *) return 1 ;;
    esac
    [ "${current:=$found}" = "$found" ] && [ -x "$target" ] || return 1
  done
  app=$current/$archives-$platform
  [ -d "$app/app" ] && [ -e "$app/bin/ruby" ] && starts
}

# Downloads the archive, and stops unless it is the one that the release has a
# checksum for.
download() {
  say "Downloading $releases/download/$tag/$archive" >&2
  fetch "$releases/download/$tag/$archive" "$downloads/$archive" progress ||
    stop "The download failed${problem:+: $problem}" "To try again, run the script again."
  if has sha256sum; then
    actual=$(sha256sum <"$downloads/$archive")
  else
    actual=$(shasum -a 256 <"$downloads/$archive")
  fi
  [ "${actual%% *}" = "$sum" ] || stop "The file that was downloaded isn't the one that the release has a checksum for, in $archive.sha256." \
    "The download may have been cut short. To try again, run the script again."
  say "Its SHA-256 is the one in the release's $archive.sha256."
}

# Unpacks the archive into a folder of its own, so that the version that was
# there stays whole.
unpack() {
  [ -d "$dir" ] || made_folder=yes
  mkdir -p "$dir" || stop "The script can't make the folder $dir."
  settle_folder
  # A folder that has the app keeps its uninstall.sh until the new one has
  # started.
  if ! read_receipt "$dir"; then
    made_uninstaller=yes
    write_uninstaller
  fi
  folder=$dir/$build number=1
  until mkdir "$folder" 2>/dev/null; do
    number=$((number + 1)) folder=$dir/$build-$number
    [ "$number" -lt 100 ] || stop "The script can't write in $dir."
  done
  unpacked=$folder
  echo "$$" >"$folder/.installing" || stop "The script can't write in $dir."
  app=$folder/$archives-$platform
  tar -xzof "$downloads/$archive" -C "$folder" || stop "The script couldn't unpack the app in $dir."
}

# Stops unless the unpacked app is whole, and starts on this computer.
check_app() {
  for command in $programs; do
    [ -x "$app/${command#*=}" ] || stop "The release's $archive has no program named ${command#*=}."
  done
  case $platform in
    *-darwin) needed=$(sed -n 's/^macos_minimum = \([0-9.]*\)$/\1/p' "$app/fledge.cfg" 2>/dev/null) of=macOS ;;
    *) needed=$(sed -n 's/^# Needs glibc \([0-9.]*\) .*/\1/p' "$app/fledge.cfg" 2>/dev/null) of=glibc ;;
  esac
  [ -z "$needed" ] || at_least "$of" "$version" "$needed"
  starts || stop "$name $release doesn't start on this computer: $trouble"
}

# Whether the Ruby in the app's folder starts, with what it says if not in
# trouble. The person's RUBYOPT and RUBYLIB, for a Ruby of their own, don't
# reach it.
starts() {
  [ -e "$app/bin/ruby" ] || return 0
  trouble=$(RUBYOPT='' RUBYLIB='' "$app/bin/ruby" -e 0 2>&1 </dev/null)
}

# Has each command start the unpacked app. A link is made beside the one
# before it and renamed over it, so at every moment a command starts one or
# the other. A rename from another file system would be two steps.
link_commands() {
  mkdir -p "$bin" || stop "The script can't make the folder $bin."
  for command in $programs; do
    ln -s "$app/${command#*=}" "$bin/.${command%%=*}.$$" || stop "The script can't write in $bin."
  done
  for command in $programs; do
    mv -f "$bin/.${command%%=*}.$$" "$bin/${command%%=*}" || stop "The script can't write in $bin."
    switched=yes
  done
}

# Writes uninstall.sh, which removes the app, and whose first line says that the
# folder has it.
write_uninstaller() {
  words=''
  for command in $programs; do
    words="$words ${command%%=*}"
  done
  say "# $origin" "#" "# Removes $name. What install.sh didn't put here stays." "" \
    "name='$name' commands='${words# }'" "dir=$(quoted "$dir")" "bin=$(quoted "$bin")" "" \
    "$rules" "" "$removing" >"$dir/uninstall.sh" || stop "The script can't write in $dir."
}

# Takes away the links that lead into the folder $1.
remove_links() {
  for link in "$bin"/*; do
    case $(readlink "$link") in
      "${1:?}"/*) rm -f "$link" ;;
    esac
  done
}

# Takes away each version in the folder $1 that no command starts, with the
# commands that it alone had.
remove_versions() {
  for version in "${1:?}"/*; do
    if ! is_version "$version" || is_used "$version" || is_unpacking "$version"; then
      continue
    fi
    remove_links "$version"
    rm -rf "${version:?}" || stop "The script couldn't remove the version in $version."
  done
}

# Takes away the versions before this one, and the app's folders of earlier
# names.
remove_previous() {
  remove_versions "$dir"
  for home in $homes; do
    folder=$(home_folder "$home") || continue
    remove_links "$folder"
    remove_versions "$folder"
    has_version "$folder" || rm -f "${folder:?}/uninstall.sh"
    rmdir "${folder:?}" 2>/dev/null
  done
}

# The line that takes all of the app in the folder $1 away.
removal() {
  printf 'sh %s' "$(quoted "$1/uninstall.sh")"
}

# For each command, says which other program of its name the person's shell
# finds, and what to run when it doesn't find this one first.
say_what_runs() {
  hidden=''
  for command in $programs; do
    word=${command%%=*} first='' other='' rest=$PATH:
    while [ -n "$rest" ]; do
      found=${rest%%:*}/$word rest=${rest#*:}
      { [ -f "$found" ] && [ -x "$found" ]; } || continue
      if [ "$(readlink "$found")" = "$app/${command#*=}" ]; then
        found=this
      else
        other=${other:-$found}
      fi
      first=${first:-$found}
    done
    [ "$first" = this ] || hidden=$word
    case $first in
      '') ;;
      this) [ -z "$other" ] || say "" "Another $word is at $other. Your shell finds this one first." ;;
      *) say "" "Another $word is at $other, and your shell finds that one first. Remove the one you don't want." ;;
    esac
  done
  [ -z "$hidden" ] || say_path_line
}

say_path_line() {
  line="export PATH=$(quoted "$bin"):\"\$PATH\"" settings=''
  case ${SHELL-} in
    */fish) line="fish_add_path --move $(quoted "$bin")" ;;
    */zsh) settings=${ZDOTDIR:-${HOME-}}/.zshrc ;;
    */bash)
      settings=${HOME-}/.bashrc
      # A terminal on macOS starts bash as a login shell, which reads the first
      # of these that there is.
      if [ "$kernel" = Darwin ]; then
        for settings in "${HOME-}/.bash_profile" "${HOME-}/.bash_login" "${HOME-}/.profile" "${HOME-}/.bash_profile"; do
          [ ! -f "$settings" ] || break
        done
      fi
      ;;
    '' | */sh | */ash | */dash | */ksh | */mksh) settings=${HOME-}/.profile ;;
    *)
      say "" "Your shell doesn't look for $hidden in $bin yet. Put that folder first on its PATH."
      return
      ;;
  esac
  [ -z "$settings" ] || line="$line && echo $(quoted "$line") >> $(quoted "$settings")"
  say "" "Your shell doesn't look for $hidden in $bin yet. To have it look there, now and in each new terminal, run:" "  $line"
}

main() {
  asked='' dir='' custom=no
  while [ $# -gt 0 ]; do
    case $1 in
      -h | --help)
        usage
        exit 0
        ;;
      --version=* | --install-dir=*)
        option=${1%%=*} value=${1#*=}
        shift
        set -- "$option" "$value" "$@"
        continue
        ;;
      --version)
        case ${2-} in '' | -*) misused "--version needs a version after it, such as --version 1.2.3" ;; esac
        asked=$2
        ;;
      --install-dir)
        case ${2-} in '' | -*) misused "--install-dir needs a folder after it, such as --install-dir ~/$name" ;; esac
        dir=$2 custom=yes
        ;;
      *) misused "This script has no option $1" ;;
    esac
    shift 2
  done

  find_platform
  check_platform
  check_tools
  find_folders
  check_folders

  trap clean_up EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  downloads=$(mktemp -d) || stop "The script can't make a folder for its downloads."
  find_release
  release=${tag#v}
  build=$(printf '%s' "$release" | tr -c 'A-Za-z0-9._+-' _)-$(printf '%.12s' "$sum")

  if is_installed; then
    switched=yes
    say "$name $release, the build for $system, is installed already, in $dir"
    write_uninstaller
    remove_previous
  else
    say "Installing $name $release for $system."
    download
    say "Putting the app in $dir"
    unpack
    check_app
    for command in $programs; do
      say "Putting the command ${command%%=*} in $bin"
    done
    link_commands
    write_uninstaller
    remove_previous
    say "Installed $name $release."
  fi
  say_what_runs
  say "" "To remove $name, run:" "  $(removal "$dir")"
}

main "$@"
exit 0

}
