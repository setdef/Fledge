# Sign and notarize an app

macOS and Windows warn before they open an app from the internet that nobody signed, and macOS refuses one Apple has not notarized. `fledge build` signs the app's code, and on macOS has Apple notarize it, when you give it the identity to sign with. A Linux app carries no signature for its system to check, so there is nothing to sign there, and fledge refuses `--sign`.

Signing needs a certificate from Apple or a certificate authority, which you get and keep; Fledge never holds your keys.

## macOS: sign

With no identity, fledge signs a windowed app's bundle ad hoc, which lets it run on the Mac that built it, and on no one else's without a warning. To sign with your Developer ID:

1. Get a Developer ID Application certificate from your Apple Developer account, and install it in your keychain.
2. Find its name:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```console
   $ security find-identity -v -p codesigning
   ```
   <!-- SPDX-SnippetEnd -->

3. Build with it:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```console
   $ fledge build --sign "Developer ID Application: Example, Inc. (ABCDE12345)"
   ```
   <!-- SPDX-SnippetEnd -->

`codesign` also takes a part of the name that only one of your certificates has, such as `"Developer ID Application"`. `--sign -` signs ad hoc, as a build with no `--sign` does for a windowed app.

`--sign` with a Developer ID Application identity is what `--notarize` needs: Apple notarizes no ad hoc signature.

fledge signs every file of code in the app with the hardened runtime, a secure timestamp, and [entitlements](#macos-give-the-app-entitlements), then the app's bundle, then its disk image. When Apple's timestamp service doesn't answer, fledge asks it again, waiting 5, 10, 20, and 40 seconds, before it fails the build with `codesign`'s words.

fledge then has `codesign` check each signature, for every processor that the file has code for. When one isn't valid, the build stops before it sends the app to Apple, and says which file it is, what `codesign` says of it, and what you can do.

`codesign` also refuses a bundle with a link that leads to nothing, or out of the bundle, such as one in your project to `/usr/share/dict/words`, or into a folder that git ignores. A link by a whole path into `/System` or `/Library` is fine. macOS runs the app all the same, so the build goes on. But Apple may refuse to notarize the app, so fledge warns you, before it sends anything to Apple, and says which link it is and where it leads:

- **If the app needs the file or folder,** put a copy of it in the link's place.
- **If only you need the link,** list it in `.gitignore`, and take it out of git if it's there. [fledge leaves out what git ignores](../reference/built-app.md#the-projects-files).
- **If a gem has the link,** do that in a copy of the gem, and give its folder to your `Gemfile` with `path:`.

When `codesign` refuses a bundle for anything else, fledge warns you with its words.

## macOS: give the app entitlements

An entitlement is a key in an app's signature by which macOS allows the app something, or holds it to something, such as the App Sandbox. To give your app one:

1. Write a property list in your project, with a key for each entitlement. For an app that runs in the App Sandbox and connects to servers, `app.entitlements` is:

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
       <key>com.apple.security.app-sandbox</key>
       <true/>
       <key>com.apple.security.network.client</key>
       <true/>
   </dict>
   </plist>
   ```
   <!-- SPDX-SnippetEnd -->

2. Name the file in `fledge.kdl`:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```kdl
   macos {
       entitlements "app.entitlements"
   }
   ```
   <!-- SPDX-SnippetEnd -->

3. Build with `--sign`, as in [macOS: sign](#macos-sign). A build with no `--sign` says which entitlements the app goes without.

4. See what the program was given:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```console
   $ codesign --display --entitlements - "dist/Cool App-arm64-darwin/Cool App.app"
   ```
   <!-- SPDX-SnippetEnd -->

The [reference](../reference/fledge-kdl.md#entitlements) says which programs of an app have them, and which variables of Xcode's the file can use.

## macOS: give the app a provisioning profile

macOS allows most of Apple's services, such as iCloud and push notifications, only to an app that holds a provisioning profile. A profile is a file from Apple that lists an app's identifier, the certificates that may sign it, and the entitlements it may have. Only a windowed app has a place for one. For an app that gets push notifications:

1. At [Apple's developer site](https://developer.apple.com/account/resources), register the identifier that `fledge.kdl` gives the app, turn on Push Notifications for it, and make a provisioning profile for macOS. Choose a development profile for an app that runs on the Macs you register, or a Developer ID profile for one that you hand out: `--notarize` refuses a profile that lists Macs. Choose the certificate that you sign with.
2. Download the profile, and keep it outside your project: it has your team's identifier in it, and `fledge build` puts a project's files in the app.
3. Add the entitlement to the file that `fledge.kdl` names:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```xml
   <key>com.apple.developer.aps-environment</key>
   <string>development</string>
   ```
   <!-- SPDX-SnippetEnd -->

4. Build with the certificate and the profile:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```console
   $ fledge build --sign "Apple Development" --provisioning-profile ~/profiles/cool-app-development.provisionprofile
   ```
   <!-- SPDX-SnippetEnd -->

5. To hand the app out, build the same project with your Developer ID and its profile:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```console
   $ fledge build --sign "Developer ID Application" --provisioning-profile ~/profiles/cool-app.provisionprofile --notarize notary
   fledge build: The app's com.apple.developer.aps-environment is production, as the provisioning profile has it; app.entitlements has com.apple.developer.aps-environment ("development").
   ```
   <!-- SPDX-SnippetEnd -->

   fledge takes the environment from the profile, so the file stays as it is. [Entitlements taken from the profile](../reference/fledge-kdl.md#entitlements-taken-from-the-profile) lists what else it fills in.

An entitlement whose value begins with your team's identifier, such as a keychain access group, takes a variable of Xcode's in its place, so that your team isn't in the project: `$(AppIdentifierPrefix)com.example.shared`.

fledge stops before it compiles anything, and says what to change, when the profile has expired, is for another identifier, doesn't list your certificate, or doesn't allow an entitlement that the file has. It doesn't check that Apple made the profile, which macOS does when it opens the app.

## macOS: turn off an entitlement of Fledge's

fledge signs every Mac app with two entitlements, each of which loosens a protection of the hardened runtime. An app that works without one is safer without it. Give its key as `<false/>` in the entitlements file, and it is in no file of the app.

| Entitlement | What the app can't do without it |
| - | - |
| `com.apple.security.cs.allow-unsigned-executable-memory` | Turn on YJIT or ZJIT. macOS ends the app, with status 137, once your code or a gem calls `RubyVM::YJIT.enable` or `RubyVM::ZJIT.enable`. Callbacks from native code, such as Fiddle's closures, work without it. |
| `com.apple.security.cs.disable-library-validation` | Load a library that another team signed, or nobody, such as one of Homebrew's. fledge signs every library in the app with your identity, so the app loads those. The app also can't be signed ad hoc, or with a certificate that Apple didn't issue, since its libraries then have no team. |

fledge can't tell from your code whether the app needs either, so run the signed app through all it does before you hand it out.

## macOS: notarize

Notarizing sends the app to Apple, which checks it and issues a ticket. fledge staples the ticket to a disk image and to a bundle, and macOS opens them without a warning, even offline. A console app is a folder, which takes no stapled ticket, so Gatekeeper looks its ticket up online.

1. Store your notary credentials in your keychain once, under a name of your choosing:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```console
   $ xcrun notarytool store-credentials notary
   ```
   <!-- SPDX-SnippetEnd -->

   `notarytool` asks for your Apple ID, your team, and an app-specific password, or an App Store Connect API key.

2. Build with your Developer ID and that name:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```console
   $ fledge build --sign "Developer ID Application: Example, Inc. (ABCDE12345)" --notarize notary
   ```
   <!-- SPDX-SnippetEnd -->

Notarizing needs the network. fledge submits the disk image, or, in a zip archive, the bundle when the app has no disk image or the folder of a console app, waits for Apple's answer, which takes minutes, and staples the ticket to the disk image and the bundle before it packs the archive. When Apple refuses, fledge prints each issue Apple's log lists, and the command that shows the whole log. Apple also looks inside an archive that the app holds, such as a `.zip` in your project, where fledge signs nothing. When an issue is inside one, fledge says which, and how to sign the code in it. In an app with `build-tools`, fledge does sign the code in [the `.gem` files of its gems](#the-gem-files-in-a-signed-mac-app), but not an object file (`.o`) there, or code in an archive inside a gem. When an issue is inside a `.gem` file, fledge says which, and what you can do about the gem. Your credentials stay in the keychain: fledge passes only the profile's name to `notarytool`.

To check the result:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ spctl --assess --type execute --verbose "dist/Cool App-arm64-darwin/Cool App.app"
```
<!-- SPDX-SnippetEnd -->

## The `.gem` files in a signed Mac app

This section is about an app with [`build-tools`](../reference/fledge-kdl.md#build-tools). Any other app [doesn't have these files](../reference/differences.md#the-gems-gem-files), so `gem pristine` run in it installs a gem's published code, which doesn't have your signature.

An app that makes others has the `.gem` file of each of its gems, in the `cache` folder beside the gems, and gives them to the apps that it makes. Apple looks inside these files too, and refuses an app for compiled code there that you didn't sign. So with `--sign`, fledge signs the code in them as it signs the rest of the app's. You change nothing in the `Gemfile` for it, whether a gem was published compiled, as `nokogiri` and `sqlite3` are, or has one compiled program in it.

A `.gem` file with such code differs from the one that its author published:

- **Each compiled program and library** has your signature in place of the author's.
- **A bundle** in the gem, such as a `.app`, also gets `_CodeSignature/CodeResources`, where macOS keeps the rest of a bundle's signature.
- **The checksums** in the file fit its new contents, so RubyGems accepts it.
- **A signature that the author made with `gem cert`** is left out, since it says that the file is as the author made it. fledge says which gems' files lost one.

Everything else is as the author packed it: the other files, and the gem's metadata. fledge changes no other `.gem` file, and none in an app that you build without `--sign`, or for another system.

Your app finds its gems, their versions, and their files as it does without `--sign`. The difference matters to:

- **Somebody who checks a file's SHA-256.** It isn't the one that the gem server gives, and it changes with each build, since a signature has the time in it. The published SHA-256 is in the app's `app/Gemfile.lock`.
- **Somebody who wants the gem itself.** Get it from its gem server, and don't publish the file from the app: it's the author's gem with your signature on its code.
- **Somebody who runs `gem pristine` in the app.** It puts back code that you signed. It compiles a gem that has an extension again, with that Mac's compiler, and you didn't sign what that makes.
- **The program of your app.** [Build an app from another app](build-from-an-app.md) has a script that works with these files.

## Windows: sign with a certificate in your store

1. Install your code-signing certificate in your certificate store, and find its thumbprint, its SHA-1 hash:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```powershell
   (Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert).Thumbprint
   ```
   <!-- SPDX-SnippetEnd -->

2. Build with it:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```console
   > fledge build --sign 0123456789ABCDEF0123456789ABCDEF01234567
   ```
   <!-- SPDX-SnippetEnd -->

fledge signs with `signtool` from the Windows SDK, with SHA-256 and DigiCert's timestamp server. It finds `signtool` on `PATH`, or in the newest Windows SDK installed. Install one with `winget install Microsoft.WindowsSDK.10.0.26100`, or put Microsoft's SDK build-tools package's folder for your processor on `PATH`.

## Windows apps: sign with your own command

For a signing service, a hardware token, or a cloud key that `signtool` alone cannot reach, give fledge the command that signs one file. It signs a Windows app that you build on Windows, or with [`--target`](../reference/platforms.md#build-for-another-platform) on macOS or Linux. The command is one for the computer that builds: `cmd.exe` runs it on Windows, and `sh` on macOS and Linux. On Windows:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
> fledge build --sign-command "C:\signing\sign.cmd %1"
```
<!-- SPDX-SnippetEnd -->

On macOS or Linux, write the command for `sh`. Here `sign.sh` is a script of yours that signs the file it is given, in place, with a signing tool that runs there:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build --target x64-mingw-ucrt --sign-command './sign.sh %1'
```
<!-- SPDX-SnippetEnd -->

Single quotes keep your shell from reading the command before fledge does. A build on macOS or Linux signs the app's files, the setup program with the uninstaller in it, and the MSIX package. Your command gets the uninstaller as a temporary file whose name has no `.exe`, so have your signing tool judge a file by its contents.

Keep a password out of the command, since your computer's other users can see the arguments of a program that runs. Have your signing tool read it from a file.

fledge runs the command once for each file, with the file's path in place of `%1`, or after the command when it has no `%1`. On Windows the path is in double quotes; on macOS and Linux `sh` gives it to the command as one argument, whatever characters are in it. Write `%1` as a word of its own, or with quotes around it alone. fledge refuses a `%1` inside a longer quoted string, such as `cmd /c "sign.cmd %1"` or `sh -c 'sign %1'`, where the path wouldn't reach your command whole, and a character in a file's name could run as a command. On Windows, it also refuses, before it signs any file, a file whose path holds a `%`, which `cmd.exe` would expand. A command that exits with a status other than 0 fails the build, which names the file. On Windows, a command that holds all three of `'`, `"`, and `` ` `` can't be quoted for the setup program's compiler; put it in a `.cmd` file, as here. To sign every build on a computer without typing it, set `FLEDGE_SIGN_COMMAND` to the command instead.

## Windows: sign with Azure Artifact Signing

With Microsoft's signing service, the command is `signtool` with the service's library and your metadata file. Set `FLEDGE_SIGN_COMMAND` to it in PowerShell, and each build you run in that window signs with it, until you close the window:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```powershell
$env:FLEDGE_SIGN_COMMAND = 'signtool sign /fd sha256 /tr http://timestamp.acs.microsoft.com /td sha256 /dlib C:\ArtifactSigning\bin\x64\Azure.CodeSigning.Dlib.dll /dmdf C:\ArtifactSigning\metadata.json %1'
fledge build
```
<!-- SPDX-SnippetEnd -->

## What gets signed, and in what order

In a Windows app, on every system, fledge signs each `.exe`, `.dll`, and `.so` first. Then each installer is signed as fledge writes it: the setup program's uninstaller, then the setup program, then the MSIX package. So the files inside each installer are signed before the installer seals them.

On macOS, fledge signs the code inside the bundle, the code in the [`.gem` files](#the-gem-files-in-a-signed-mac-app) of an app with `build-tools` too, then any console programs the bundle holds beside the app, then the bundle, then the disk image.

## What signing doesn't do

- An MSIX package for the Microsoft Store is signed by the Store; build it unsigned, with `allow-unsigned=#false` in `fledge.kdl`'s `msix` node, so that its publisher stays the one Partner Center gave you.
- A phone's app is signed by Xcode or Gradle, when you build its project.
