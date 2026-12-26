#!/bin/sh
# Written by fledge ios project, again each time: the build phase "Copy Ruby
# and the app" of the app's Xcode project, which Xcode runs through /bin/sh. It
# copies Ruby and the app into the app's fledge/ folder, and makes the
# frameworks iOS loads Ruby's and the gems' libraries from, since iOS loads
# compiled code only from an app's executable and frameworks.

# SPDX-SnippetBegin
# SPDX-SnippetCopyrightText: 2026 setdef
# SPDX-License-Identifier: MIT-0
# SPDX-SnippetComment: Ported from the build phase script of Outfit's
#   docs/how-to/embed-in-an-ios-app.md (github.com/outfit-rb/.github). Changed to
#   copy Fledge's fledge/ folder over Ruby's, to make the gems' libraries'
#   frameworks from a second list, to give each library its framework's
#   install name, to make again only the frameworks whose inputs changed,
#   to remove those an earlier build made of libraries since gone, and to
#   have Xcode sign the app again when what the phase put in it changed.
set -eu
ruby="$PROJECT_DIR/OutfittedRuby.xcframework/$FLEDGE_SLICE"
gems="$PROJECT_DIR/Libraries/$FLEDGE_SLICE"
platform=iPhoneOS
if [ "$PLATFORM_NAME" = iphonesimulator ]; then platform=iPhoneSimulator; fi
root="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/fledge"
frameworks="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
# An unchanged build starts a handful of processes here, not some for each
# of a hundred libraries: on a busy Mac those take longer than the rest of
# the build. So one awk reads the lists, one md5 reads every file, and the
# links are made once, in a tree that each build copies.

# The names of the frameworks this phase made, for the next build to remove
# those of a library the project no longer has.
made="$TARGET_TEMP_DIR/fledge-frameworks.txt"
# What each framework was last made of, and what was made.
stamps="$TARGET_TEMP_DIR/fledge-stamps.txt"
# The links of the lists, as a tree to copy over the app's fledge/ folder.
links="$TARGET_TEMP_DIR/fledge-links"
# The digest of all that the phase put in the app the last time.
put="$TARGET_TEMP_DIR/fledge-app.md5"
# Each framework and its library, and each link.
wanted="$TARGET_TEMP_DIR/fledge-wanted.txt"
linked="$TARGET_TEMP_DIR/fledge-linked.txt"
tab="$(printf '\t')"

# The app's symbolic links, which the project lists and holds none of, so
# that it survives a copy that can't keep links: a line each, the link's path
# under fledge/, a tab, and what it leads to.
symlinks="$PROJECT_DIR/fledge.symlinks"

# Each line of a list is a framework's name, a tab, and a path under the
# app's fledge/ folder, or none for a library that no link leads to. The
# library of one in Ruby's list is the file at that path in the slice, and
# of one in the gems' the file of its name beside the list. A line may name
# a framework an earlier one named, and OutfittedRuby's, which the app
# embeds already, gets only its link.
for list in "$ruby/outfit.links" "$gems/fledge.links" "$symlinks"; do
  if [ ! -r "$list" ]; then
    echo "error: $list, a list of the libraries and links to make, can't be read" >&2
    exit 1
  fi
done

# Everything a framework is made of, but its name, its library, and its
# privacy manifest: this script, the slice, the identity Info.plist gives,
# Xcode's build, whose tools make it, and how it is signed.
common="$(printf '%s\n' "$(md5 -q "$0")" "$FLEDGE_SLICE $platform" "$PRODUCT_BUNDLE_IDENTIFIER $MARKETING_VERSION" \
  "${XCODE_PRODUCT_BUILD_VERSION:-}" "${CODE_SIGNING_ALLOWED:-NO} ${EXPANDED_CODE_SIGN_IDENTITY:-}" "${OTHER_CODE_SIGN_FLAGS:-}" | md5 -q)"

mkdir -p "$frameworks" "$TARGET_TEMP_DIR"
: > "$wanted"
: > "$linked"
awk -F "$tab" -v ruby="$ruby" -v gems="$gems" -v wanted="$wanted" -v linked="$linked" '
  $1 != "OutfittedRuby" && !($1 in named) {
    named[$1] = 1
    print $1 "\t" (FILENAME == ARGV[1] ? ruby "/" $2 : gems "/" $1) > wanted
  }
  $2 != "" { print $1 "\t" $2 > linked }
' "$ruby/outfit.links" "$gems/fledge.links"

# The frameworks an earlier build made that no list names now go, and the
# list of those made names every one this build may leave, before any is
# made, so that a build that fails partway loses track of none.
listed=" $(cut -f 1 "$wanted" | tr '\n' ' ')"
if [ -f "$made" ]; then
  while IFS= read -r name; do
    case $listed in
      *" $name "*) ;;
      *) rm -rf "${frameworks:?}/$name.framework" ;;
    esac
  done < "$made"
fi
cut -f 1 "$wanted" > "$made"

rm -rf "$root"
ditto "$ruby/lib" "$root/lib"
ditto "$ruby/libexec" "$root/libexec"
ditto "$ruby/include" "$root/include"
ditto "$PROJECT_DIR/fledge" "$root"

# records: a line for each framework of everything it is made of and what
# was made: a framework is kept only while its line is as it was when the
# phase made it, so that a changed input, or a binary something else wrote,
# has it made again. A file that isn't there is a "-".
records() {
  while IFS="$tab" read -r name library; do
    for file in "$library" "$ruby/privacy/$name.xcprivacy" "$frameworks/$name.framework/$name" "$frameworks/$name.framework/Info.plist"; do
      if [ -f "$file" ]; then printf '%s\0' "$file"; fi
    done
  done < "$wanted" > "$stamps.files"
  xargs -0 md5 -r < "$stamps.files" | awk -v common="$common" -v ruby="$ruby" -v frameworks="$frameworks" '
    function digest(file) { return (file in digests) ? digests[file] : "-" }
    FNR == NR { digests[substr($0, index($0, " ") + 1)] = $1; next }
    {
      name = substr($0, 1, index($0, "\t") - 1)
      folder = frameworks "/" name ".framework"
      print name "\t" common " " digest(substr($0, index($0, "\t") + 1)) " " digest(ruby "/privacy/" name ".xcprivacy") " " \
        digest(folder "/" name) " " digest(folder "/Info.plist")
    }
  ' - "$wanted"
}

# framework NAME LIBRARY: makes NAME.framework of a copy of the dynamic
# library LIBRARY, and signs it.
framework() {
  folder="$frameworks/$1.framework"
  rm -rf "$folder"
  mkdir -p "$folder"
  cp "$2" "$folder/$1"
  # The tool warns that it invalidates the code signature, which codesign
  # makes anew, and Xcode would show the warning as the build's.
  said="$("$install_name_tool" -id "@rpath/$1.framework/$1" "$folder/$1" 2>&1)" || {
    printf '%s\n' "$said" >&2
    exit 1
  }
  cat > "$folder/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>$1</string>
  <key>CFBundleIdentifier</key><string>$PRODUCT_BUNDLE_IDENTIFIER.$1</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>$1</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>$MARKETING_VERSION</string>
  <key>CFBundleSupportedPlatforms</key><array><string>$platform</string></array>
  <key>CFBundleVersion</key><string>$MARKETING_VERSION</string>
  <key>MinimumOSVersion</key><string>15.0</string>
</dict>
</plist>
PLIST
  if [ -f "$ruby/privacy/$1.xcprivacy" ]; then
    cp "$ruby/privacy/$1.xcprivacy" "$folder/PrivacyInfo.xcprivacy"
  fi
  if [ "${CODE_SIGNING_ALLOWED:-NO}" = YES ]; then
    # OTHER_CODE_SIGN_FLAGS holds codesign's flags, split at spaces as
    # Xcode splits them.
    # shellcheck disable=SC2086
    codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" --timestamp=none ${OTHER_CODE_SIGN_FLAGS:-} "$folder"
  fi
}

records > "$stamps.now"
if [ -f "$stamps" ]; then last="$stamps"; else last=/dev/null; fi
awk -F "$tab" '
  FILENAME == ARGV[1] { last[$0] = 1; next }
  FILENAME == ARGV[2] { if (!($0 in last)) changed[$1] = 1; next }
  $1 in changed
' "$last" "$stamps.now" "$wanted" > "$stamps.make"
if [ -s "$stamps.make" ]; then
  install_name_tool="$(xcrun --find install_name_tool)"
  while IFS="$tab" read -r name library; do
    framework "$name" "$library"
  done < "$stamps.make"
  records > "$stamps.now"
fi
mv "$stamps.now" "$stamps"

# The links, made again only when a list or this script changed: a link for
# each path, relative, from the tree to the framework's binary in the app,
# and the app's own links as it has them.
key="$(cat "$0" "$ruby/outfit.links" "$gems/fledge.links" "$symlinks" | md5 -q)"
if [ ! -d "$links" ] || [ "$key" != "$(cat "$links.key" 2>/dev/null)" ]; then
  rm -rf "${links:?}" "$links.key"
  mkdir -p "$links"
  while IFS="$tab" read -r name path; do
    up=.
    folders=$path
    while case $folders in */*) true ;; *) false ;; esac; do
      up=$up/..
      folders=${folders#*/}
    done
    case $path in
      */*) mkdir -p "$links/${path%/*}" ;;
    esac
    ln -s "$up/../Frameworks/$name.framework/$name" "$links/$path"
  done < "$linked"
  while IFS="$tab" read -r path target; do
    case $path in
      */*) mkdir -p "$links/${path%/*}" ;;
    esac
    ln -s -- "$target" "$links/$path"
  done < "$symlinks"
  printf '%s\n' "$key" > "$links.key"
fi
ditto "$links" "$root"

# Xcode signs the app again only when a file it follows changed, such as
# Info.plist, and it follows none that this phase writes. It does sign an app
# that has no signature, so when what the phase put in the app differs from
# the last time, the phase removes the signature: before it writes the
# digest, so that a build stopped between the two removes it again. The
# digest is of every entry's type, mode, and link target, every file's
# bytes, and the stamps of the frameworks.
(cd "$root" && find . -print0) > "$put.files"
(cd "$root" && xargs -0 stat -f '%p %N %Y' < "$put.files") > "$put.list"
(cd "$root" && find . -type f -print0) > "$put.files"
(cd "$root" && xargs -0 md5 -r < "$put.files") >> "$put.list"
cat "$stamps" >> "$put.list"
LC_ALL=C sort -o "$put.list" "$put.list"
now="$(md5 -q "$put.list")"
if [ "$now" != "$(cat "$put" 2>/dev/null)" ]; then
  rm -rf "${TARGET_BUILD_DIR:?}/${WRAPPER_NAME:?}/_CodeSignature"
  printf '%s\n' "$now" > "$put"
fi
# SPDX-SnippetEnd
