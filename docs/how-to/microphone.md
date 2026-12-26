# Record sound in a Mac app

macOS lets a signed app use the microphone when the app has two things: the entitlement `com.apple.security.device.audio-input` in its signature, and in its `Info.plist` the key `NSMicrophoneUsageDescription`, the sentence that macOS shows the person when it asks them. This guide makes Voice Note, an app that records ten seconds of sound. It takes a Mac, and [fledge and Ruby](../tutorial.md).

## Write the program

Make a folder, `voice_note`, and write `main.rb` in it. The program records with macOS's `AVAudioRecorder`, which it reaches through Ruby's `fiddle`, so you don't add a gem:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
require "fiddle"

module Mac
  Fiddle.dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation")
  OBJC = Fiddle.dlopen("/usr/lib/libobjc.A.dylib")
  POINTER = Fiddle::TYPE_VOIDP

  def self.function(name, takes, returns)
    Fiddle::Function.new(OBJC[name], takes, returns)
  end

  CLASS = function("objc_getClass", [POINTER], POINTER)
  SELECTOR = function("sel_registerName", [POINTER], POINTER)

  def self.[](name) = CLASS.call(name)

  # Sends an Objective-C message whose arguments are all pointers.
  def self.tell(receiver, message, *arguments, returns: POINTER)
    function("objc_msgSend", [POINTER] * (arguments.size + 2), returns)
      .call(receiver, SELECTOR.call(message), *arguments)
  end
end

path = File.join(Dir.home, "voice-note.wav")
name = Mac.tell(Mac["NSString"], "stringWithUTF8String:", path)
url = Mac.tell(Mac["NSURL"], "fileURLWithPath:", name)
settings = Mac.tell(Mac["NSDictionary"], "dictionary")
recorder = Mac.tell(Mac.tell(Mac["AVAudioRecorder"], "alloc"),
  "initWithURL:settings:error:", url, settings, nil)
abort "Can't record to #{path}" if recorder.null?

abort "Recording didn't start" unless Mac.tell(recorder, "record", returns: Fiddle::TYPE_BOOL)
sleep 10
Mac.tell(recorder, "stop", returns: Fiddle::TYPE_VOID)
```
<!-- SPDX-SnippetEnd -->

It writes the recording to `voice-note.wav` in your home folder. An app that records through a gem takes the same entitlement and the same key.

## Ask for the microphone

Three more files say what the app is and what it asks for. In `fledge.kdl`, make it a windowed app, since a console app has no `Info.plist`, and give the paths of the other two:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
name "Voice Note"
kind windowed
identifier "com.example.VoiceNote"
macos {
    entitlements "app.entitlements"
    info-plist "Info.plist"
}
```
<!-- SPDX-SnippetEnd -->

`app.entitlements` has the entitlement:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.device.audio-input</key>
    <true/>
</dict>
</plist>
```
<!-- SPDX-SnippetEnd -->

`Info.plist` has the sentence. `LSUIElement` keeps the app out of the Dock, since it has no window:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>NSMicrophoneUsageDescription</key>
    <string>Voice Note records what you say.</string>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
```
<!-- SPDX-SnippetEnd -->

## Build and record

1. In the folder, build the app and sign it ad hoc, which gives it the entitlement without a certificate:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```console
   $ fledge build --sign -
   ```
   <!-- SPDX-SnippetEnd -->

2. Open the app:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```console
   $ open "dist/Voice Note-arm64-darwin/Voice Note.app"
   ```
   <!-- SPDX-SnippetEnd -->

   macOS shows your sentence and asks whether Voice Note may use the microphone. Click Allow. To change the answer later, go to System Settings, then Privacy & Security, then Microphone.

3. Open the app again, say something for ten seconds, and play what it recorded:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```console
   $ afplay ~/voice-note.wav
   ```
   <!-- SPDX-SnippetEnd -->

Without `NSMicrophoneUsageDescription`, macOS ends the app when it uses the microphone, and `fledge build --sign` says so as it builds. A build with no `--sign` gives the app no entitlement, and says on standard error which one the app goes without.

## Hand it out

Build with your Developer ID and have Apple notarize the app, as in [Sign and notarize an app](signing.md). Your files stay as they are. [Info.plist keys](../reference/fledge-kdl.md#infoplist-keys) says which keys Fledge writes and the file can't have. For the camera, the entitlement is `com.apple.security.device.camera` and the key is `NSCameraUsageDescription`.
