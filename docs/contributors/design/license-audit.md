# License audit

Every app carries a runtime, so a runtime's licenses are every app developer's. The license audit's policy, `LicensePolicy`, refuses GPL and AGPL code in a runtime, and admits LGPL code only linked into a program that isn't Fledge's, with the program's source and the library's published beside the runtime, so that a person can build the program again with another copy of the library. The audit enforces that on each runtime as it is built, and writes the notices and the SBOM the release publishes. It never judges an app's gems, which are the developer's choice.

## What licenses Fledge may ship

Under ADR 111, Outfit's licensing rulings determine what Fledge puts in an app or its installers, and the developer's choices stay outside them. The audit doesn't enforce that: `LicensePolicy` is a policy of Fledge's, one for a platform's two runtimes, and it admits code under licenses that Outfit rules "opt-in only" or hasn't ruled on, such as the LGPL, the MPL-2.0, and the CPL-1.0, with their source where the license asks for it (#270).

## The pieces

| Piece | Role |
| - | - |
| `runtime/licenses.yml` | the license map: each component of every runtime, the files that belong to it, its SPDX license expression, its notice text, and how it is linked; plus each platform's system libraries and the byte signatures that find a component compiled into another file |
| `runtime/audited.yml` | what the audit found in each platform's runtime, generated: each gem's license, the files it accounted for, and what it found embedded |
| `LicenseAudit` | audits one runtime tree for a platform: owns every file by its most specific component, reads compiled files' needs, and applies the policy |
| `LicenseAudit::Inventory`, `::Component`, `::Binaries` | the files and their owners; one component; what each compiled file needs and what is compiled into it |
| `LicenseAudit::Policy`, `Fledge::LicensePolicy` | categorizes an SPDX expression, taking the least restrictive alternative of an `OR` and the most restrictive part of an `AND`, and says what each category requires |
| `LicenseAudit::OutfitRuby` | the files of a runtime's ruby that the audit leaves to Outfit's, by Outfit's SBOM, and Outfit's notices and SBOM, which Fledge's refer to |
| `LicenseAudit::CopyleftText` | finds copyleft license text in files, such as inside a cached gem, which must have been reviewed |
| `LicenseAudit::Notices`, `::Spdx`, `::SourceBundle` | write the runtime's `NOTICES`, its SPDX SBOM accounting for every file and link, and the bundle of LGPL components' sources and build instructions |
| `LicenseAudit::Report`, `::Violation`, `::Failure`, `::CLI` | the result, each breach of the policy, and the command CI runs |
| `LicensingPage` | writes `docs/reference/licensing.md` and `runtime/audited.yml` from every platform's runtime |
| `.github/workflows/licensing-record.yml` | once a run of CI on trunk passes, pushes the `audited.yml` that run wrote, and the page written from it, when trunk's differ (`.github/scripts/licensing-record.sh`) |

## Outfit's ruby

Every runtime holds Outfit's ruby whole, and Fledge relies on Outfit's audit for it (ADR 110, ADR 111). Outfit's audit holds that ruby to Outfit's rulings and writes its notices and SBOM, which the runtime keeps in `notices/outfit/`. Fledge's audit judges the rest by Fledge's policy: the launchers, the runtime's `bin/ruby`, the RubyGems defaults, the tools, and any file of Outfit's that the build changed. Fledge's `NOTICES.txt` lists those, and names Outfit's notices as the ones for the ruby. Fledge's SBOM lists them too, and refers to Outfit's as an external document, which holds the ruby that the runtime CONTAINS and the libraries that Fledge's files DYNAMIC_LINK.

The audit takes a file as Outfit's only when Outfit's SBOM lists its path in the ruby, which a Windows runtime keeps in `ruby/`, with its SHA-256 (for a file in an Android runtime's `OutfittedRuby.aar`, the audit reads it inside the AAR, and takes the extensions that `outfit.links` lists as the files at the paths it lists, where Outfit's SBOM names them; an iOS runtime's `OutfittedRuby.xcframework` keeps its two slices at the runtime's top, where the SBOM names them, so for iOS the audit takes Outfit's files from the top and not from each slice's prefix), and only when that SBOM has the SHA-256 that Outfit's release lists in its `SHA256SUMS`, which the pin lists too. So nothing in the tree alone makes the audit take a file as Outfit's, and a file Fledge replaced, such as `bin/ruby`, is Fledge's to account for.

The map's components list none of the LGPL code in Outfit's rubies, since the audit judges none of Outfit's files, and the licensing page can't read Outfit's notices from `runtime/audited.yml`. So `outfit_lgpl` in `runtime/licenses.yml` lists the LGPL code in Outfit's rubies for the page, by platform and by Outfit's ruby, and the page gives the folder of a library's source where the runtime keeps it, under `notices/outfit/` (`LicenseAudit::OutfitRuby.app_path`). The audit fails a runtime whose ruby lacks a library's file or its source's folder as listed. It doesn't find a library Outfit's ruby holds that the list lacks, so a move of Outfit's pin needs a read of its notices for each ruby.

Two other ways were weighed. Merging Outfit's notices and SBOM into Fledge's would give one file of each, but would rewrite Outfit's documents, so nobody could check them against Outfit's release, and Fledge would carry code to merge SPDX documents. Auditing Outfit's files with Fledge's map again would need an entry for every component Outfit compiles in, a copy of what Outfit's audit already keeps.

## Components that only an opt-in runtime has

`runtime/licenses.yml` marks a component `optin_only` when ADR 111 puts it in a platform's opt-in runtime alone: AppImage's runtime, each library linked into it (libfuse among them), and their sources. `LicenseAudit` fails a default runtime that holds an `optin_only` component, by any file it owns or any file it is compiled into, with the rule `optin-only`, whatever the component's license. `SourceBundle` leaves such a component out of a default runtime's bundle, so a default Linux runtime has no `-lgpl-sources` bundle and no `notices/sources/`. The page and `runtime/audited.yml` read these components from the map, since no default runtime holds them.

## The categories

`LicensePolicy` puts every license in one of five categories, from least to most restrictive:

| Category | Licenses | What a runtime may do with it |
| - | - | - |
| notice only | MIT, BSD, Apache-2.0, ISC, Zlib, Ruby, PSF-2.0, the Unicode licenses, and the rest of `NOTICE_ONLY` | anything, keeping its notice |
| file level | MPL-2.0, EPL-2.0 | ship its files unmodified, with its notice |
| source offer | CPL-1.0 | ship it with its source published |
| shared library | the LGPL versions | ship it only linked into a program that isn't Fledge's, with that program's source and its own, so that the program can be built with another copy |
| forbidden | everything else, GPL and AGPL included, and any expression the policy can't read | nothing: the audit fails |

A license `WITH` an exception the policy lists (the GCC runtime exception, Bison's, LLVM's) is notice only.

## What the audit refuses

- A file no component owns, or a compiled file its component doesn't list.
- A library a compiled file needs that neither the system nor the runtime provides.
- LGPL code inside another file, found by its byte signatures (`libxcrypt` linked into `bin/ruby`, say), or an LGPL library linked into the launcher or any binary whose source isn't published.
- A component whose license asks for its source, without the source published.
- A gem in the runtime under a forbidden license, one that declares none, or a cached gem holding copyleft text nobody reviewed.
- A file whose SHA-256 isn't the one its entry pins (rcedit's and llvm-readobj's), and a component whose version changed from the pin.
- On macOS, a Mach-O file that needs a newer macOS than the floor, or declares none.

The audit runs inside every runtime build, so a runtime that breaks the policy is never archived, and runs again on each platform's archive when `docs/reference/licensing.md` is regenerated.

## Traps

- **Add the component first.** A new library in a runtime fails the audit until its entry in `licenses.yml` lists its files, license, and notice. Write the entry before the pin in `sources.yml`.
- **Generated files are generated.** `docs/reference/licensing.md` and `runtime/audited.yml` say so in their headers; change `tasks/licensing_page.rb` or the map, and regenerate with `rake licensing[DIR]`. When a change to what a runtime holds leaves them behind on trunk, CI writes them, as the next trap says.
- **Trunk's record trails the runtimes.** Only CI builds every platform's runtime, so a commit that changes what a runtime holds, such as a pin's move, can't carry the record of it, and a run that failed for that would be red with nothing to fix or revert. So each run of CI writes the record and the page from the runtimes it built or took, in its `release-files` job, and fails only when a runtime breaks the policy or the page can't be written. Cutter's release job publishes the page that run wrote, so no release rests on trunk's copy. Once a run on trunk passes every job, `licensing-record.yml` writes the page from that run's `audited.yml` on trunk's tip, since a later commit may have changed the map or the page's prose, and pushes the two files in a separate commit when they differ.
- **The record's commit starts no run.** `licensing-record.yml` pushes with its run's token, and GitHub starts no workflow for a push made with that token, so the commit can't start a chain of runs; the next push's run checks it with the commits before it. The release's GitHub App could push too, but its push would start a full run of CI for two generated files. GitHub also starts no run of `licensing-record.yml` when a run that a workflow's token started ends, such as the run of Cutter's version commit; that run takes its runtimes from its parent's run, whose end started one already. When Cutter writes its version commit on a record's commit, which has no run, `tasks/version_commit.rb` steps past the records to the commit before them and takes that commit's run as the proof, since a record changes no file a check reads but the record, which every run writes again; past more records than the plan job checks out (`VersionCommit::HISTORY`), the version commit's run does all its work.
- **An older run never writes over a newer record.** Runs end out of order, as a run attempted again does. `licensing-record.sh` puts the commit whose run's runtimes the record describes in the `Audited-commit` trailer of the record's commit, and writes nothing from a run of a commit that comes before the one in trunk's newest such trailer.
- **A rebase can meet the record's commit.** A person whose push GitHub refuses because such a commit reached trunk first rebases as after any other. The two files conflict only with a commit that changes them too: take trunk's `runtime/audited.yml`, and run `bundle exec rake licensing` to write the page from it. The pin watch starts each try from trunk's new tip, so it never meets one.
- **The notices describe the runtime alone.** They say so, and point at the source bundle of each release that publishes the runtime, with VERSION in its name, since a runtime holds no version of Fledge's ([Runtimes](runtimes.md)); an app's gems and code are the developer's to give notices for.

## What the audit doesn't do

- Judge the gems an app depends on. `fledge build` ships a gem whatever its license.
- Give legal advice. `docs/reference/licensing.md` cites the licenses' sections and says to ask a lawyer.
