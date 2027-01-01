# License audit

Every app carries a runtime, so a runtime's licenses are every app developer's. Under ADR 111, Outfit's licensing rulings decide what Fledge may put in a runtime. The audit holds each runtime to them as it is built, and writes the notices and the SBOM the release publishes. It never judges an app's gems, which are the developer's choice.

## What licenses Fledge may ship

`Fledge::LicensePolicy` is Outfit's ruling on an SPDX license expression: "both", "opt-in only", or none. Its tables hold the licenses Outfit's [`licensing.md`](https://github.com/outfit-rb/build-tools/blob/trunk/docs/contributors/licensing.md) rules on, as the commit that `lib/fledge/license_policy.rb` names has them. Fledge makes no rulings of its own, so a license that Outfit hasn't ruled on has none, and Fledge adds nothing under it.

The audit judges each component Fledge adds by that ruling and by the runtime it is in:

| Ruling | A default runtime | An opt-in runtime |
| - | - | - |
| both | may hold it | may hold it |
| opt-in only | may not, but for a tool that only makes an app | may hold it, with its source in the runtime or published |
| none | may not | may not |

An `OR` takes the most permissive alternative, an `AND` the strictest part, and a `WITH` counts its exception only where Outfit rules on it: the GCC runtime library exception for any license, LLVM's exception for Apache-2.0, and Bison's for GPL-3.0-or-later. A gem's licenses are alternatives, as RubyGems lists them.

## What an app without the opt-in may hold

**The rule:** an app, an installer, a package, or a phone's project whose `fledge.kdl` doesn't choose `opt-in-components` holds, of what Fledge chooses to put in it, only what Outfit rules "both". A license with no ruling counts as one that isn't. Nothing of an opt-in runtime or an opt-in ruby is in it, whatever its license.

You don't have to add a component to a list for the rule to reach it. Three doors hold to it, and each reads what is there:

| Door | What it refuses | Where |
| - | - | - |
| the build of a default runtime | a file no component owns; a component, or the source of one, not ruled "both"; an opt-in ruby of Outfit's, or a package in Outfit's SBOM not ruled "both" | `LicenseAudit`, before `RuntimeBuilder` packs the runtime |
| the build of an app or a phone's project | a runtime whose SBOM, or Outfit's, lists a package not ruled "both" or is an opt-in one's; a runtime with no SBOM; a gem of Fledge's, for `build-tools`, whose license isn't ruled "both"; any file with the bytes of a tool that only makes an app | `Fledge::DefaultContents` and `Assembly::FledgeTool`, before `Assembly` writes the archive, the installers, and the packages, which all come from the one folder it checked, and before `MobileProject` writes the project |
| the gathering of a release's files | a default runtime that the second door would refuse | `ReleaseFiles`, before it moves a file |

The doors overlap so that a fault in one doesn't reach an app.

**What may be in a default runtime though its license isn't ruled "both"** is a tool that `fledge build` runs and that no app or installer holds any part of, since it asks nothing of the app's developer. The map says so with `tool_only`, and NSIS's compiler, `tools/nsis/Bin/makensis.exe`, is the only one: a test fails when the map marks another component or file so. The SBOM marks it too, and the second door refuses an app with a file of its bytes, whatever the file is called. If a tool copies part of itself into what it makes, map that part as a component of its own, as NSIS's stubs are.

**What the doors can't see** is code that a compiler on the developer's computer links into a gem's extension: GCC's C++ and unwinding libraries, MinGW-w64's startup and thread code, LLVM's compiler-rt, and Rust's standard library, and the NDK's `libc++_shared.so`, which `fledge build` copies into an Android app. Those are all under licenses Outfit rules "both", as their projects publish them, and nothing reads the licenses of the copies on that computer. When you have a build link or copy something else, check its license against [Outfit's rulings](https://github.com/outfit-rb/build-tools/blob/trunk/docs/contributors/licensing.md) first.

## The pieces

| Piece | Role |
| - | - |
| `runtime/licenses.yml` | the license map: each component of every runtime, the files that belong to it, its SPDX license expression, its notice text, and how it is linked; plus each platform's system libraries and the byte signatures that find a component compiled into another file |
| `runtime/audited.yml` | what the audit found in each platform's runtime, generated: each gem's license, the files it accounted for, and what it found embedded |
| `LicenseAudit` | audits one runtime tree for a platform: owns every file by its most specific component, reads compiled files' needs, and applies Outfit's rulings |
| `LicenseAudit::Inventory`, `::Component` | the files and their owners; one component |
| `LicenseAudit::Policy`, `Fledge::LicensePolicy` | Outfit's ruling on an SPDX expression, and what the audit does with each ruling in each kind of runtime |
| `LicenseAudit::OutfitRuby` | the files of a runtime's ruby that the audit leaves to Outfit's, by Outfit's SBOM, and Outfit's notices and SBOM, which Fledge's refer to |
| `LicenseAudit::OutfitBill` | what Outfit's SBOM says of the components that are opt-in only and of each gem's license |
| `LicenseAudit::DefaultRuby` | whether a default runtime's ruby is Outfit's default one, with nothing in it but what Outfit rules "both" |
| `LicenseAudit::OptInHoldings` | what a runtime lacks of the opt-in only components that Outfit's SBOM lists |
| `LicenseAudit::PhoneApp` | where a phone's app holds a file of Outfit's ruby, which the app's build moves |
| `LicenseAudit::CopyleftText` | finds copyleft license text in files, such as inside a cached gem, which must have been reviewed |
| `LicenseAudit::Notices`, `::Spdx`, `::SourceBundle` | write the runtime's `NOTICES`, its SPDX SBOM accounting for every file and link, and the bundle of the sources and build instructions of the components whose licenses ask for them |
| `LicenseAudit::SourceFolder`, `::SourceReadme` | one folder of source that a runtime and its bundle hold, a class for each kind, and the bundle's `README.txt` |
| `LicenseAudit::BuildFile` | the paths a `BUILD.txt` gives, each of which must lead to a file |
| `LicenseAudit::Report`, `::Violation`, `::Failure`, `::CLI` | the result, each breach of the rulings, and the command CI runs |
| `LicensingPage`, `::OptInSection` | writes `docs/reference/licensing.md` and `runtime/audited.yml` from every platform's runtime and its opt-in runtime; the section on what only an opt-in runtime contains |
| `.github/workflows/licensing-record.yml` | once a run of CI on trunk passes, pushes the `audited.yml` that run wrote, and the page written from it, when trunk's differ (`.github/scripts/licensing-record.sh`) |

## Outfit's ruby

Every runtime holds Outfit's ruby whole, and Fledge relies on Outfit's audit for what each of its files is (ADR 110, ADR 111). Outfit's audit holds that ruby to Outfit's rulings and writes its notices and SBOM, which the runtime keeps in `notices/outfit/`. Fledge's audit judges the rest by Outfit's rulings: the launchers, the runtime's `bin/ruby`, the RubyGems defaults, the tools, and any file of Outfit's that the build changed. Fledge's `NOTICES.txt` lists those, and names Outfit's notices as the ones for the ruby. Fledge's SBOM lists them too, and refers to Outfit's as an external document, which holds the ruby that the runtime CONTAINS and the libraries that Fledge's files DYNAMIC_LINK.

The audit takes a file as Outfit's only when Outfit's SBOM lists its path in the ruby, which a Windows runtime keeps in `ruby/`, with its SHA-256 (for a file in an Android runtime's `OutfittedRuby.aar`, the audit reads it inside the AAR, and takes the extensions that `outfit.links` lists as the files at the paths it lists, where Outfit's SBOM names them; an iOS runtime's `OutfittedRuby.xcframework` keeps its two slices at the runtime's top, where the SBOM names them, so for iOS the audit takes Outfit's files from the top and not from each slice's prefix), and only when that SBOM has the SHA-256 that Outfit's release lists in its `SHA256SUMS`, which the pin lists too. So nothing in the tree alone makes the audit take a file as Outfit's, and a file Fledge replaced, such as `bin/ruby`, is Fledge's to account for.

Which of Outfit's rubies a runtime took is Fledge's to answer for, since a pin that lists an opt-in ruby as a default one would put it in the app of every project that never chose it, with SHA-256s that all match. So `DefaultRuby` fails a default runtime whose SBOM of Outfit's lists a package that isn't ruled "both", or whose ruby is named as an opt-in one: Outfit puts `_optin` in the names of an opt-in ruby's files and of its SBOM. The name counts by itself, because an opt-in ruby may hold nothing opt-in only, as macOS's did before GMP. A license with no ruling fails too, since `LicensePolicy.ruling` answers none for an expression with one unruled part, which could hide an opt-in only part beside it; a release of Outfit's with a license new to `LicensePolicy`'s tables therefore waits until a person adds the ruling. Failing only what is ruled "opt-in only" lost because of what it would let through.

A ruby that a project chose ([Runtimes](runtimes.md#the-release-that-a-project-chose)) is one that the audit never saw. The join makes Fledge's notices and SBOM refer to that ruby's, and refuses a ruby that lacks source its notices give, and `fledge build` refuses it for a default runtime by the rule of `DefaultRuby`. It takes Outfit's word for the rest, as the audit does.

The map's components list none of the LGPL code in Outfit's rubies, since the audit judges none of Outfit's files. What the licensing page says of it comes from Outfit's SBOM, which lists each component by its license: `OutfitBill` takes those Outfit rules "opt-in only", with the files each is linked into and the folder of its source, which is the package of the same download. The page writer reads them from each platform's default and opt-in runtime into `runtime/audited.yml`, so a library that Outfit's next release adds, moves, or drops reaches the page with nobody editing a list. It also takes each component that only the opt-in ruby holds and whose license `LicensePolicy` has no ruling on, since a default ruby holds only what is ruled "both". `runtime/audited.yml` gives each file by its path in an app, since the page tells a developer where the component is: a phone's app holds it elsewhere than the runtime does, in the APK's `lib/ABI/` or in a framework that the slice's `outfit.links` names (`PhoneApp`). The tests of the page give it components of their own in place of the recorded ones, so that a record CI writes for another release of Outfit's can't turn them red. The page lists a component under any license, since it says where to read the license and never what the license asks: Outfit's rulings have documentation tell a developer to read the licenses and comply, never how. `outfit_lgpl` in `runtime/licenses.yml` holds only what the SBOM can't say: which of Fledge's programs hold a component beside the files the SBOM names, as the launcher holds glibc's start code beside `bin/ruby`.

The audit fails a runtime that lacks a file or a folder of source that the SBOM gives for an opt-in only component (it looks among the files it walked, since a library in an Android runtime's AAR is no file of the tree), one that may be taken under the LGPL or the GPL, which ask for its source, with no source in the SBOM, and a component that `outfit_lgpl` names and the SBOM lacks. CC-BY-2.5 and the other licenses Outfit rules "opt-in only" ask for no source, so their components need none. An expression with a choice needs the source when any alternative asks for it, since a developer may take any.

Options that lost: a hand-written list of libraries for each ruby, as `outfit_lgpl` was, which a move of Outfit's pin could leave short with nothing failing; and a test comparing that list with the SBOM, since each new library of Outfit's would turn `trunk` red and wait for a person. Judging an opt-in runtime whole in the page writer lost to reading its SBOM alone: CI's license checks audit every opt-in runtime already.

Two other ways were weighed. Merging Outfit's notices and SBOM into Fledge's would give one file of each, but would rewrite Outfit's documents, so nobody could check them against Outfit's release, and Fledge would carry code to merge SPDX documents. Auditing Outfit's files with Fledge's map again would need an entry for every component Outfit compiles in, a copy of what Outfit's audit already keeps.

## What the bills of materials describe

An app holds both bills as the runtime has them. Each describes what was released, and not the app: `Assembly::RuntimeFolder` and `MobileProject` leave files behind that they list, such as headers, static libraries, and [the `.gem` files of Ruby's gems](gems.md#one-copy-of-each-gem). The app still has every license text: each gem's license files are among those that Ruby unpacks (compared by bytes for every gem with a `.gem` file in Outfit's 1.5.0 rubies for arm64 macOS, x86_64 Linux, x64 Windows, iOS, and Android, January 1, 2027), and the notices refer to those.

`DefaultContents` and `Sbom` read packages and the files of tools from the bills, and never whether a listed file is in the app.

## Components that only an opt-in runtime has

A component whose license Outfit rules "opt-in only" needs no mark in `runtime/licenses.yml`: the audit fails a default runtime that holds one, with rule `policy`. libfuse, linked into AppImage's runtime, and NSIS's source are such components. `optin_only` marks a component that Outfit's ruling doesn't reach, because its own license is ruled "both", and that is part of one that is opt-in only: AppImage's runtime itself, each other library linked into it, and its source. A default runtime that holds any of its files, or has it compiled into one, fails with the rule `optin-only`. `SourceBundle` leaves both kinds out of a default runtime's `notices/sources/`, which every app copies, so a default Linux runtime has no `-lgpl-sources` bundle and no `notices/sources/`. The page and `runtime/audited.yml` read these components from the map, since no default runtime holds them.

### A tool that only makes an app

NSIS's `makensis.exe` contains NSIS's LZMA encoder, under the CPL-1.0, whichever compressor a setup script names, and Outfit rules the CPL "opt-in only". The map has it apart from the rest of NSIS: `nsis-installer` is what every setup program is made of, ruled "both", and `nsis-lzma-stub` is the stub that only an opt-in runtime holds. A default Windows runtime still holds NSIS, since `fledge build` runs `makensis.exe` to make a setup program, and no app contains it: `Assembly::RuntimeFolder` leaves the runtime's tools folder out of every app, and a default app's setup program holds NSIS's bzip2 stub, which the CPL doesn't reach. The map says so for that component, with `tool_only` and the reason. A test fails when a file of a tool the map marks so is outside the runtime's tools folder, and the SBOM of a default runtime says in such a package's comment that it is one, so that `Fledge::Sbom#opt_in_only` doesn't name it. The runtime's archive does contain `makensis.exe`, and the CPL asks that a program distributed in object code say that its source is available, so the release publishes NSIS's source beside a default Windows runtime, and the runtime's notices name it. The runtime's `notices/sources/` holds no NSIS source, since an app copies that folder.

The release also publishes `makensis` for macOS and Linux ([Runtimes](runtimes.md#makensis-for-macos-and-linux)), which no runtime holds, so the audit never sees it. It is the same program under the same licenses, and in no app, since `fledge build` unpacks it in its work folder. `RuntimeBuilder::Makensis` lists what it links, refuses to build it when Outfit hasn't ruled on one of those licenses, and writes its `NOTICES.txt`, which says which file of the release holds NSIS's source.

### glibc's start code on ARM64 Linux

GCC links glibc's start code into every program. glibc 2.28's, for ARM64, has no exception for linking and is under the LGPL-2.1-or-later. ARM64's opt-in runtime is built against glibc 2.28, so its launcher and `bin/ruby` contain it, and its map entry, `glibc-start`, says they do. Its default runtime is built against 2.39, whose start code has the exception. No string in the code says which glibc it is from, so the entry has no evidence string, and the audit reads what the program needs of glibc instead. Start code calls `__libc_start_main`, which glibc 2.34 gave a version of its own: a program linked against 2.39 needs `GLIBC_2.34`, and one linked against 2.28 needs nothing newer than `GLIBC_2.17` for it (read with `objdump -T` in v0.31.0's two ARM64 runtimes). So the entry's `until_glibc: "2.34"` gives the component to each program that needs nothing that new, and a default runtime with such a program fails. glibc 2.34 to 2.36 would pass with no exception; no image that `runtime/sources.yml` pins has one of them.

LGPL-2.1, section 6(a), asks for the library's source and for what is needed to link the program again with a modified library. The audit fails an opt-in runtime unless both folders of `source_in_runtime` hold a file: Outfit's glibc source, which Outfit's ruby has in `notices/outfit/sources/glibc/`, and the source of Fledge's launcher and `bin/ruby` with `BUILD.txt`, in `notices/sources/fledge-programs/`. `SourceBundle` writes the second into every opt-in runtime of a platform whose map entry says `own_source`, and into that platform's release bundle. It copies `runtime/launcher/` whole, and `BUILD.txt` names the files each program is compiled from (`RuntimeBuilder::OutfitLinux::LAUNCHER_FILES`, `RUBY_FILES`), so that the build and the text can't differ.

## The release's source bundle

A release's bundle has to be enough by itself for the code inside the programs Fledge adds, so it holds those sources and doesn't point to another file for them. Outfit's glibc source is one, and the bundle copies it from the runtime it is published beside. Which folders of Outfit's it takes follows from the map's `source_in_runtime`, which the audit already holds to Outfit's SBOM. A library of Outfit's that a program only loads, such as GNU MP, is in the runtime with its source, and the bundle's `README.txt` gives that folder and the file of Outfit's release that has it too, the address from Outfit's notices and the tag from the pin.

The bundle lays its folders out as `notices/` does, `sources/` and `outfit/sources/`, so that one `BUILD.txt`, the same bytes in the runtime and the bundle, can give a path such as `../../outfit/sources/glibc/`. `BuildFile` fails the build when a path leads to no file.

Outfit's `BUILD.txt` files stay as Outfit wrote them, since the audit takes a file as Outfit's only by its SHA-256. Their paths start at the folder of Outfit's ruby, where a runtime's `notices/outfit/` is Outfit's `notices/`, so Fledge's `BUILD.txt` beside them says so, and `BuildFile` reads their `notices/` paths that way. A path Fledge gives in its own `BUILD.txt` without `../` is checked only when the code that writes the text records it, as each `SourceFolder` does with `here`.

## What the audit refuses

- A file no component owns, or a compiled file its component doesn't list.
- A library a compiled file needs that neither the system nor the runtime provides.
- A component of Outfit's ruby that is opt-in only, with a file or its source missing ([Outfit's ruby](#outfits-ruby)).
- LGPL code inside another file, found by its byte signatures (`libxcrypt` linked into `bin/ruby`, say), unless the map says it is linked into that file.
- In a default runtime, an opt-in ruby of Outfit's, or a ruby whose SBOM lists a package that Outfit doesn't rule "both" ([Outfit's ruby](#outfits-ruby)).
- A component under a license Outfit hasn't ruled on, or one it rules "opt-in only" in a default runtime, but for a tool that only makes an app.
- A component under a license Outfit rules "opt-in only" whose source is neither published nor in the runtime, and an LGPL library linked into a file whose own source is neither.
- A gem in the runtime under a license Outfit hasn't ruled on or rules "opt-in only" in a default runtime, one that declares none, or a cached gem holding copyleft text nobody reviewed.
- A file whose SHA-256 isn't the one its entry pins (llvm-readobj's), and a component whose version changed from the pin.
- On macOS, a Mach-O file that needs a newer macOS than the floor, or declares none.

The audit runs inside every runtime build, so a runtime that breaks the rulings is never archived, and runs again on each platform's archive when `docs/reference/licensing.md` is regenerated.

## Traps

- **Add the component first.** A new library in a runtime fails the audit until its entry in `licenses.yml` lists its files, license, and notice. Write the entry before the pin in `sources.yml`.
- **Generated files are generated.** `docs/reference/licensing.md` and `runtime/audited.yml` say so in their headers; change `tasks/licensing_page.rb` or the map, and regenerate with `rake licensing[DIR]`. When a change to what a runtime holds leaves them behind on trunk, CI writes them, as the next trap says.
- **Trunk's record trails the runtimes.** Only CI builds every platform's runtime, so a commit that changes what a runtime holds, such as a pin's move, can't carry the record of it, and a run that failed for that would be red with nothing to fix or revert. So each run of CI writes the record and the page from the runtimes it built or took, in its `release-files` job, and fails only when a runtime breaks the policy or the page can't be written. Cutter's release job publishes the page that run wrote, so no release rests on trunk's copy. Once a run on trunk passes every job, `licensing-record.yml` writes the page from that run's `audited.yml` on trunk's tip, since a later commit may have changed the map or the page's prose, and pushes the two files in a separate commit when they differ.
- **The record's commit starts no run.** `licensing-record.yml` pushes with its run's token, and GitHub starts no workflow for a push made with that token, so the commit can't start a chain of runs; the next push's run checks it with the commits before it. The release's GitHub App could push too, but its push would start a full run of CI for two generated files. GitHub also starts no run of `licensing-record.yml` when a run that a workflow's token started ends, such as the one that Cutter starts for what waited to be released; the record that such a run leaves behind is written once the next push's run has passed.
- **An older run never writes over a newer record.** Runs end out of order, as a run attempted again does. `licensing-record.sh` puts the commit whose run's runtimes the record describes in the `Audited-commit` trailer of the record's commit, and writes nothing from a run of a commit that comes before the one in trunk's newest such trailer.
- **A rebase can meet the record's commit.** A person whose push GitHub refuses because such a commit reached trunk first rebases as after any other. The two files conflict only with a commit that changes them too: take trunk's `runtime/audited.yml`, and run `bundle exec rake licensing` to write the page from it. The pin watch starts each try from trunk's new tip, so it never meets one.
- **The notices describe the runtime alone.** They say so, and point at the source bundle of each release that publishes the runtime, with VERSION in its name, since a runtime holds no version of Fledge's ([Runtimes](runtimes.md)); an app's gems and code are the developer's to give notices for.

## What the audit doesn't do

- Judge the gems an app depends on. `fledge build` ships a gem whatever its license.
- Give legal advice, or say how to comply. `docs/reference/licensing.md` says to read each license, comply with it, and ask a lawyer for advice.
