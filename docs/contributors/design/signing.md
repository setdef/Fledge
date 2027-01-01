# Signing

This part signs a desktop app's code with the developer's identity, and on macOS has Apple notarize it. It holds no keys: it runs the system's signing tool, or the developer's own command, and passes it only names.

## The pieces

| Piece | Role |
| - | - |
| `Signing.for` | picks the signer for a platform from the CLI's options: `MacSigning`, `WindowsSigning`, `SignCommand`, or none, and refuses an option the platform can't use |
| `MacSigning` | decides what of an app is signed, in which order, and with which options: the hardened runtime, a timestamp, and entitlements; signs folders, bundles, and disk images |
| `MacSigning::Codesign` | runs `codesign`, and runs it again when Apple's timestamp server doesn't answer ([Retries](#retries)); has it check each signature it made |
| `MacSigning::UniversalFile` | takes a file for several processors apart, and puts it together again ([Universal files](#universal-files)) |
| `MacSigning::Certificate` | asks `codesign` for the certificate of an identity, and its team |
| `Entitlements`, `Entitlements::Grant` | read a project's entitlements file, and work out what the app's code is signed to be allowed ([What a Mac app is allowed](#what-a-mac-app-is-allowed)) |
| `Entitlements::Obstacles` | why macOS wouldn't open the app with them |
| `Entitlements::Descriptions` | the devices an app is allowed and can't ask a person for |
| `Entitlements::Environments` | the entitlements whose value comes from the provisioning profile |
| `Entitlements::Variables` | fills in Xcode's variables in the file's values |
| `ProvisioningProfile`, `ProvisioningProfile::None` | what a profile allows, to which app and certificate, and until when |
| `PropertyList` | reads a property list as untrusted input, and writes one |
| `MacSigning::InsideOut`, `MacSigning::Place` | put the code of an app's inner bundles in the order to sign it in ([Bundles inside an app](#bundles-inside-an-app)) |
| `MacSigning::Seals`, `MacSigning::LooseLink` | have `codesign` check the app's bundles once all of the app is signed, and say what it refuses ([Which verdicts stop a build](#which-verdicts-stop-a-build)) |
| `MacSigning::GemFiles`, `MacSigning::GemFile` | find the `.gem` files of an app that have code in them, and put the signed code there ([The `.gem` files of an app](#the-gem-files-of-an-app)) |
| `GemRewrite`, and its `Tar` and `Gzip` | change files in a `.gem`, and leave the rest as its author packed it |
| `Notary`, `Notary::Log` | submits to Apple's notary service with `notarytool`, waits, and staples; reads Apple's issues, and says what to do about one inside an archive |
| `WindowsSigning` | runs the Windows SDK's `signtool` with a certificate thumbprint, SHA-256, and a timestamp |
| `SignCommand`, `SignCommand::Cmd`, `SignCommand::Sh` | runs the developer's command once per file, with the path in place of `%1`, as the shell of the computer that builds reads one ([A file's name and the shell](#a-files-name-and-the-shell)) |
| `WindowsSdk` | finds an SDK tool on `PATH` or in the newest installed Windows SDK |
| `Signing.code_files` | finds the files to sign by their first bytes, not their names |

## Where signing comes in the build

Signing seals files, so it comes after everything that changes them, and before everything that packs them:

1. **The app folder.** Assembly signs once every file is in place: every Mach-O file that isn't an object file on macOS; every PE `.exe`, `.dll`, and `.so` on Windows. Files are signed in batches, in a stable order. On macOS, the code in the `.gem` files of an app with `build-tools` is signed in the same step.
2. **The Mac bundle.** `MacBundle#finish` puts the provisioning profile in the bundle, signs the bundle's resources, then the console programs it holds, then the bundle itself with the app's identifier. With no identity, it signs the bundle ad hoc.
3. **The installers.** The disk image is signed after `hdiutil` writes it. The uninstaller is signed and then the setup program, the first by a command that makensis runs as it writes them ([A file's name and the shell](#a-files-name-and-the-shell)). An MSIX package is signed after it is written.
4. **Notarizing,** after the installers and before the archive: the disk image, or else the bundle, or else the folder, zipped with `ditto`. Stapling changes the bundle and the image, so the archive packs the stapled ones.

Because every app's specifics are in `fledge.cfg`, the launcher compiles nothing of one app in (ADR 001): what signing seals is the runtime's launcher, renamed, with, on Windows, the version resources and icon `fledge build` wrote.

## What a Mac app is allowed

`templates/macos/entitlements.plist` has the two entitlements every signed Mac app gets. A project's file adds to them and takes them away, and `Grant` answers two sets: the program's, and that of all the app's other code. A set goes to `codesign` as a file in a temporary folder that only this account reads, since a team's identifier may be in it. An app whose project has no file is signed with the template itself, comment and all.

- **The two sets differ only by what the project asks for.** An entitlement of the project's in the runtime's `ruby` would let any script that a person runs with it act as the app. One of Fledge's that the project turns off is out of both: every program of an app runs the same Ruby and gems, and one left in `ruby` would keep in the app the weakness that its developer meant to remove.
- **What macOS won't open is refused, not warned of,** in a build that signs, since the app would be of no use. Which entitlements need a provisioning profile is taken from what macOS does. Each of 17 keys outside `com.apple.security.`, one of an invented name among them, ended an ad hoc signed program as it started, and none of 13 keys inside it did. `com.apple.security.app-sandbox` ended a program outside a bundle, and not one in a bundle. `com.apple.application-identifier` alone, though outside, ended none (macOS 27.2.1, December 26, 2026).
- **Ruby's compilers need `allow-unsigned-executable-memory` itself.** Without it, YJIT and ZJIT each ended an ad hoc signed app with status 137, with `com.apple.security.cs.allow-jit` in its place too, since they make memory executable without `MAP_JIT`. Fiddle's closures needed neither. The App Sandbox changed none of this (macOS 27.2.1, December 26, 2026).
- **The team comes from a signature.** `--sign` takes part of a certificate's name, or its hash, and only `codesign` knows which certificate that finds. So `Certificate` signs an empty file and reads what `codesign` says of it. It does so only for a project whose file needs a team, or for a profile, which lists the certificates that may sign, since `codesign` can ask a person to unlock a keychain.

- **Only an environment's value gives way to the profile's.** Every other value says what the app does, such as which containers it opens, so another one in its place would be another app's. The profile's value is used, and printed, only when it is one that Apple documents, since nothing else of a profile may be in a message.
- **A profile is read with OpenSSL,** which takes it out of its CMS signature on every system, so its tests run on every system. The signature is checked against the certificate in the file, which finds a damaged one. Whether Apple made it is macOS's to judge as it opens the app. A copy of Apple's root certificate in Fledge would be one more thing to keep current.
- **Apple calls a profile's format undocumented,** and its TN3125 says that a binary copy in it, `DER-Encoded-Profile`, is what macOS reads. Fledge reads the property list, which TN3125 describes, so a move of Apple's can break `ProvisioningProfile` alone.

Options that lost:

- **`security cms -D`** to open a profile, which only a Mac has.
- **Reading the certificate with `security find-identity`.** It lists every identity of the person's, and Fledge would match a name to one of them by rules that are `codesign`'s.
- **Entitlements as nodes of `fledge.kdl`.** Their values are strings, lists, and dictionaries, and Apple's pages and Xcode show them as a property list, which a developer can copy.

## Bundles inside an app

A gem or a project can have a bundle in it, such as a `.app` or a framework. codesign signs the whole bundle when it is given the bundle's program, and seals each file in it as it is then. Code in the bundle that is signed later breaks that seal, and codesign refuses a bundle that has unsigned code where code belongs. So `MacSigning` signs every other file first, in batches, and then each bundle, the innermost first, one at a time.

codesign doesn't tell a bundle by its folder's name. A program is a bundle's when an `Info.plist` beside it, or in a `Resources` folder beside it, lists it as `CFBundleExecutable`, as in an app laid out as iOS has it, or a framework with no versions. Xcode writes some of these lists in binary form, which Fledge can't read. Then every file beside the list waits for the code in the folders beside it, and one named as the folder is signed last.

Apple's `--deep` lost. It signs code only in the places where a bundle's code belongs, so a library in `Resources` would stay unsigned.

## Which verdicts stop a build

macOS on Apple silicon ends a program whose code doesn't fit its signature. It runs one whose bundle codesign refuses for a link, or for a broken seal (macOS 27.2.1, January 1, 2027). So codesign gets two questions:

- **Is the file's signature valid, for each of its processors?** `MacSigning::Codesign` asks this of each file as soon as it is signed, with `--ignore-resources`, so that the rest of a bundle has no part in the answer. If the answer is no, the build stops.
- **Does codesign accept each bundle?** `MacSigning::Seals` asks this once all of the app is signed, since code that is signed later changes a bundle. If the answer is no, the build warns and goes on. Apple may refuse such an app, and hasn't been asked about one.

`--strict` alone refuses a link that leads out of a bundle or to nothing. A project or a gem can have such a link for good reasons of its own, and the app works. codesign's words aren't enough there: it stops at the first link to nothing, says `No such file or directory`, and gives no path. So `Seals` looks for the links in a bundle that codesign refused. It gives codesign's words when it finds none, or when codesign refuses the bundle without `--strict` too.

Options that lost:

- **One strict check of each file, as soon as it is signed.** Given a bundle's program, codesign judges the whole bundle, so a link stopped the build, and the message blamed the program.
- **No `--strict` check at all.** The developer would learn of the link from Apple, if at all.
- **A refused bundle stops a build with `--notarize`.** Nobody knows that Apple refuses it, and the build would keep the developer from finding out.
- **The links looked for without asking codesign.** `LooseLink` has codesign's rule for which links it refuses, and a change of Apple's would then have Fledge warn of a link that codesign accepts.

## Universal files

A universal file has a part for each of several processors, and a program outside a bundle can have an `Info.plist` embedded in each part. codesign reads the list of one part, and signs every part as if it had that one. Where another part has a different list, or none, its signature is invalid, and codesign exits with 0 all the same. rb-fsevent 0.11.2's `fsevent_watch` is such a program. When the part that codesign reads has no list, every part verifies. So does the program of a bundle, whose list is the bundle's (macOS 27.2.1, January 1, 2027).

So `MacSigning::Codesign` has codesign verify what it signed. It signs each part of a universal file that fails in a file of its own, puts the parts back, and has the whole verified again. A file that still fails stops the build, since Apple could refuse it once the app is sent, and macOS on somebody else's Mac. Each file is verified before the bundle around it is signed, because a file changed after that would break the bundle's seal. The code in a `.gem` goes the same way.

Options that lost:

- **Every universal file signed by its parts.** Fledge would take apart and join files that codesign signs well.
- **The embedded lists compared before codesign runs.** Fledge would have a copy of codesign's rule for which part it reads, and nobody would notice when Apple changes it. The signatures would still have to be verified, since files can fail for other reasons.
- **One list for all parts, or the arm64 part alone.** Either changes more of an author's file than its signature.
- **Apple's `lipo` to take files apart and join them.** It comes with Xcode's command line tools, which nobody needs for an app whose gems are all published compiled. codesign comes with macOS.
- **ruby-macho's `FatFile` to join them.** It sorts the parts, and leaves the version of pointer authentication out of what the file's table says of an arm64e part. `UniversalFile` keeps both as codesign wrote them.

## The `.gem` files of an app

Only an app with `build-tools` [has these files](gems.md#one-copy-of-each-gem). Apple's notary service opens each and judges the code in it, so `MacSigning#sign_folder` signs that code too. It does so once the app's files are in place, and before a bundle's signature seals them. That is where the signer, its entitlements, and its retries are, and the runtime's `.gem` files are in place by then too. A gem for every platform can have a compiled program in it, so what counts is the bytes in the file, not the gem's platform.

`GemFile#place` decides what is signed for a `.gem`:

- **The installed files,** when the app has each of the gem's files as it came. They are signed once, and the signed bytes go in the `.gem`. So `gem pristine` puts back the same bytes, a bundle's seal included. Two signatures of one file would differ in their times.
- **A copy unpacked in a temporary folder,** when the build changed one, as `RunPaths` does. The `.gem` keeps what its author linked, and gets a signature alone.

codesign signs a whole bundle when it is given the bundle's program, and needs the files around it, so a gem is always signed as a folder, never as single files.

`GemRewrite` keeps each tar header's bytes, and `metadata.gz` whole. It writes the data, its checksums, and no `.sig` member, since a signature of `metadata.gz` alone would still verify in a file that its author never saw.

Options that lost:

- **In `AppGems`, where a gem becomes entries.** Nothing there knows of signing, the runtime's `.gem` files never pass through it, and a build that fails later would have asked Apple for timestamps first.
- **The installed files for every gem.** One that lost a run path would differ from the author's in more than its signature.
- **Every gem signed in a temporary folder.** It is the simplest. But each file would be signed twice, and after `gem pristine` the bundle that the app is in would no longer match its seal, for a gem that has only a library.
- **`gem build`, or RubyGems' `TarWriter`.** Both write other times and owners, and `gem build` writes the metadata again in the form of the RubyGems that runs.
- **The system's `tar`.** It takes owners and times from the disk.
- **A mark in the file or its name that says Fledge changed it.** RubyGems and Bundler find the file by its name, and the metadata is the author's. The developer's name is in the code's signature, and the SHA-256 shows the change.

## A file's name and the shell

The developer's command goes to a shell, and the files it signs have names that an app or a gem brought. `SignCommand::Sh` gives the path to `/bin/sh` as the script's first positional parameter and writes `"$1"` where `%1` stands, so sh never reads the name. `cmd.exe` has no such parameter: the path is in double quotes in the command line, which keep every character a name on NTFS can hold but `%`, so `SignCommand::Cmd` refuses a name with one. Both refuse a `%1` inside a longer quoted string, where the quotes around the path, or around `$1`, would close the developer's.

Options that lost:

- **Escaping the path into the command for sh.** The escaping depends on the quotes `%1` sits in, so it takes a reader of sh's grammar, and a mistake in it runs what is in a name.
- **Signing a copy under a plain name.** The command would get another path than the file's, and a signing tool that shows or logs a name would show the wrong one.
- **Escaping `%` for cmd.exe** by closing the quotes around `^%`. A batch file that passes the argument to another expands it again.

A setup program's uninstaller is packed into it as makensis writes it, so only makensis can have it signed, and makensis writes the file's path into the command it runs. `Nsis::Finalizer` keeps each shell from what it would misread:

- **cmd.exe** gets the developer's command from makensis for both files, through `!uninstfinalize` and `!finalize`.
- **sh** (`Nsis::Finalizer::Sh`) gets from makensis only the uninstaller, a file that makensis names itself, under `/tmp`. `SignCommand` signs the setup program once makensis has written it, since that path has the app's name and the developer's folders in it. The command is in a file in the build's work folder, which sh finds by the variable `FLEDGE_SIGN_SCRIPT`, so makensis, which replaces `${NAME}` in what it reads, never sees it.

## Sealing a Mac bundle ad hoc

A windowed Mac app with no `--sign` is still signed: macOS runs a bundle only when its program's signature seals `Info.plist` and every other file, in `_CodeSignature/CodeResources`. `MacBundle` is given what seals it:

| Piece | Role |
| - | - |
| `MacBundle::Codesign` | on a Mac, runs `codesign --force --sign -` on the bundle |
| `Rcodesign` | elsewhere, fetches the pinned rcodesign (`rcodesign.yml`) through `Runtimes`, and runs `rcodesign sign --exclude=**` |
| `CodeResources` | adds to rcodesign's list the links a Windows disk lacks |

`--exclude=**` leaves every file inside the bundle as it is, as `codesign` does without `--deep`; without it, rcodesign signs each of them again. rcodesign also reads signing keys from configuration files and `RCODESIGN_` variables, so `Rcodesign` gives it an empty configuration file and clears the variables: a build away from a Mac signs ad hoc, and reads no key.

rcodesign 0.29.0 wrote the same `CodeResources`, byte for byte, as `codesign` did for a windowed app of 3,000 files, and for one with nested bundles and links (macOS 27.2). It differs for a link in a `.lproj` folder, which `codesign` marks optional. The program's signature differs, and `codesign --verify --deep --strict` accepts it. CI holds every build of rcodesign that Fledge runs to that ([Sealed Mac apps](project-tools.md#sealed-mac-apps)).

A Windows disk keeps no link, and a bundle has them in `Contents/MacOS`, in the runtime, and wherever the project or a gem has one, each listed in `CodeResources`. So `Assembly` hands the seal the links the build recorded, `CodeResources` adds them, and rcodesign signs the program once more, with that list, since the signature holds its hash. The second signature gives the same bytes as the first would have.

The second run takes its paths relative to the bundle's `Contents`, from that folder. rcodesign reads `SCOPE:VALUE` in `--info-plist-file` and `--code-resources-file`, so it takes a Windows drive's letter for the scope, signs without the file, and exits with 0: `codesign` then says that the bundle's code has no resources.

Options that lost:

- **A seal of Fledge's own,** with ruby-macho, which signs a file and writes no `CodeResources`: the list and its rules are Apple's format, and Fledge would carry them for good.
- **Refusing a windowed Mac app away from a Mac,** which leaves a developer without a Mac unable to ship one.
- **Publishing rcodesign with each release,** or in a runtime's kit: Fledge would distribute a program under the MPL-2.0 and the licenses of what it links, for a build on one kind of computer.
- **Pinning it in `runtime/sources.yml`,** which every runtime's key reads, so that a move of rcodesign would build every runtime again. No runtime holds it, and the code that runs it is what CI tests it with, so the pin stands beside that code, in `lib/`.
- **Making the links on Windows,** which fails for an account that may not make them. A junction, which every account can make, leads only to a folder, and the runtime has links to files.

## Retries

Apple's timestamp service and `hdiutil` fail now and then for reasons outside the build. `MacSigning::Codesign` runs `codesign` again after 5, 10, 20, and 40 seconds when its output reports a timestamp failure, and nothing else. Every other failure fails the build at once, with the tool's words.

## Traps

- **The plist gem unmarshals data unless told not to,** so `PropertyList` alone calls its reader. The gem also reads much that isn't a sound list. It drops a key that has no value, so `PropertyList` counts the keys.
- **Each build gives a `.gem` another SHA-256,** since a signature has its time in it. So nothing can record the SHA-256 of an app's `.gem` and expect it in the next version of the app ([Gems of the app that Fledge is in](gems.md#gems-of-the-app-that-fledge-is-in)).
- **Credentials never reach a command line.** `--notarize` takes a keychain profile's name; the credentials stay in the keychain. A Windows identity is a certificate's thumbprint in the store. Anything else would show in the process list.
- **An ad hoc signature takes no timestamp,** and Apple notarizes no ad hoc signature, so `Signing.for` refuses `--notarize` with `--sign -`.
- **NSIS must quote the signing command.** `Nsis::Script` picks a quote character the command doesn't contain, and refuses a command that contains all three.
- **The Microsoft Store signs Store packages.** An MSIX signed by Fledge never carries the unsigned OID; one left unsigned does unless `fledge.kdl` says not to, since its publisher must then match Partner Center's exactly.

## What this part doesn't do

- Sign Linux apps, which their systems don't check.
- Sign phone apps: Xcode and Gradle sign the projects Fledge writes.
- Store, create, or renew certificates.
