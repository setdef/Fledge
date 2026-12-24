#!/bin/sh
# Written by fledge ios project, again each time: the build phase "Copy Ruby
# and the app" of fledge-spec.yml, which Xcode runs through /bin/sh. It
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
#   and to remove those an earlier build made of libraries since gone.
set -eu
ruby="$PROJECT_DIR/OutfittedRuby.xcframework/$FLEDGE_SLICE"
gems="$PROJECT_DIR/Libraries/$FLEDGE_SLICE"
platform=iPhoneOS
if [ "$PLATFORM_NAME" = iphonesimulator ]; then platform=iPhoneSimulator; fi
root="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/fledge"
frameworks="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
# The names of the frameworks this phase made, for the next build to remove
# those of a library the project no longer has, and for each a stamp of
# what it was made of and what was made (stamp).
made="$TARGET_TEMP_DIR/fledge-frameworks.txt"
stamps="$TARGET_TEMP_DIR/fledge-frameworks"
install_name_tool="$(xcrun --find install_name_tool)"

# Everything a framework is made of, but its name, its library, and its
# privacy manifest: this script, the slice, the identity Info.plist gives,
# Xcode's build, whose tools make it, and how it is signed.
common="$(md5 -q "$0")
$FLEDGE_SLICE $platform
$PRODUCT_BUNDLE_IDENTIFIER $MARKETING_VERSION
${XCODE_PRODUCT_BUILD_VERSION:-}
${CODE_SIGNING_ALLOWED:-NO} ${EXPANDED_CODE_SIGN_IDENTITY:-}
${OTHER_CODE_SIGN_FLAGS:-}"

mkdir -p "$frameworks" "$stamps"
rm -rf "$root"
ditto "$ruby/lib" "$root/lib"
ditto "$ruby/libexec" "$root/libexec"
ditto "$ruby/include" "$root/include"
ditto "$PROJECT_DIR/fledge" "$root"

# stamp NAME LIBRARY: what NAME.framework is made of, when LIBRARY is its
# library, and what stands there made: a framework is kept only while both
# are as they were when it was made, so that a changed input, or a binary
# something else wrote, has it made again.
stamp() {
  folder="$frameworks/$1.framework"
  printf '%s\n' "$common"
  md5 -q "$2"
  if [ -f "$ruby/privacy/$1.xcprivacy" ]; then md5 -q "$ruby/privacy/$1.xcprivacy"; fi
  if [ -f "$folder/$1" ] && [ -f "$folder/Info.plist" ]; then md5 -q "$folder/$1" "$folder/Info.plist"; fi
}

# framework NAME LIBRARY: NAME.framework of a copy of the dynamic library
# LIBRARY, signed, made unless the last build's is still of it.
framework() {
  folder="$frameworks/$1.framework"
  now="$(stamp "$1" "$2")"
  if [ -f "$stamps/$1" ] && [ "$now" = "$(cat "$stamps/$1")" ]; then return; fi
  rm -f "$stamps/$1"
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
  stamp "$1" "$2" > "$stamps/$1"
}

# link NAME PATH: a link at PATH, under the app's fledge/ folder, to the
# binary of NAME.framework.
link() {
  up=.
  case $2 in
    */*) up="$(dirname "$2" | sed 's:[^/][^/]*:..:g')" ;;
  esac
  mkdir -p "$(dirname "$root/$2")"
  rm -f "$root/$2"
  ln -s "$up/../Frameworks/$1.framework/$1" "$root/$2"
}

# make_frameworks LIST FOLDER: the framework and the link each line of LIST
# names, the name of a framework, a tab, and a path under the app's fledge/
# folder, or none for a library that no link leads to. The library is
# FOLDER's file of that name, or with no FOLDER the file at the path, which
# the link replaces. A line may name a framework
# an earlier one made, and OutfittedRuby's, which the app embeds already,
# gets only its link.
names=" "
make_frameworks() {
  while IFS="$(printf '\t')" read -r name path || [ -n "$name" ]; do
    case $names in
      *" $name "*) ;;
      *)
        if [ "$name" != OutfittedRuby ]; then
          if [ -n "$2" ]; then framework "$name" "$2/$name"; else framework "$name" "$root/$path"; fi
        fi
        names="$names$name "
        ;;
    esac
    if [ -n "$path" ]; then link "$name" "$path"; fi
  done < "$1"
}

# The frameworks an earlier build made that no list names now go, and the
# list of those made names every one this build may leave, before any is
# made, so that a build that fails partway loses track of none.
tab="$(printf '\t')"
listed=" $(cut -d "$tab" -f 1 "$ruby/outfit.links" "$gems/fledge.links" | sort -u | tr '\n' ' ')"
if [ -f "$made" ]; then
  while IFS= read -r name; do
    case $listed in
      *" $name "*) ;;
      *) rm -rf "${frameworks:?}/$name.framework" "${stamps:?}/$name" ;;
    esac
  done < "$made"
fi
for name in $listed; do
  if [ "$name" != OutfittedRuby ]; then printf '%s\n' "$name"; fi
done > "$made"

make_frameworks "$ruby/outfit.links" ""
make_frameworks "$gems/fledge.links" "$gems"
# SPDX-SnippetEnd
