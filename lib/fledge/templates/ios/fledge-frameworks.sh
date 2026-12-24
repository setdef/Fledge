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
#   frameworks from a second list, to remove the frameworks an earlier build
#   made, and to give each library its framework's install name.
set -eu
ruby="$PROJECT_DIR/OutfittedRuby.xcframework/$FLEDGE_SLICE"
gems="$PROJECT_DIR/Libraries/$FLEDGE_SLICE"
platform=iPhoneOS
if [ "$PLATFORM_NAME" = iphonesimulator ]; then platform=iPhoneSimulator; fi
root="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/fledge"
frameworks="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
# The names of the frameworks this phase made, for the next build to remove
# those of a library the project no longer has.
made="$TARGET_TEMP_DIR/fledge-frameworks.txt"
install_name_tool="$(xcrun --find install_name_tool)"

mkdir -p "$frameworks" "$TARGET_TEMP_DIR"
if [ -f "$made" ]; then
  while IFS= read -r name; do
    rm -rf "${frameworks:?}/$name.framework"
  done < "$made"
fi
: > "$made"
rm -rf "$root"
ditto "$ruby/lib" "$root/lib"
ditto "$ruby/libexec" "$root/libexec"
ditto "$ruby/include" "$root/include"
ditto "$PROJECT_DIR/fledge" "$root"

# framework NAME LIBRARY: makes NAME.framework of a copy of the dynamic
# library LIBRARY, and signs it.
framework() {
  folder="$frameworks/$1.framework"
  printf '%s\n' "$1" >> "$made"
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

make_frameworks "$ruby/outfit.links" ""
if [ -f "$gems/fledge.links" ]; then make_frameworks "$gems/fledge.links" "$gems"; fi
# SPDX-SnippetEnd
