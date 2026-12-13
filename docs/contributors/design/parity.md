# Parity

Fledge's central promise is that an app's Ruby behaves as it does under `ruby main.rb`, or `bundle exec`. Parity is how the project holds itself to that: it builds probe apps, has them report what Ruby sees, and compares each report with the same probe run under the runtime's Ruby, as a developer would run it. A difference fails the check unless a justification says why it must be.

## The pieces

| Piece | Role |
| - | - |
| `tasks/parity.rb`, `rake parity` | on a desktop: builds the probe, a gem-shaped app, and the time zone app, runs each built and as a reference, and compares the reports. `rake "parity[PLATFORM,copyleft]"` does the same for apps built on the platform's copyleft runtime |
| `Parity::Reports`, `::Difference` | reads a report (the last marked line of output), normalizes paths so the two runs compare, and lists what differs, element by element |
| `Parity::Justification`, and the lists of them for desktops and for phones (`Parity::MOBILE_JUSTIFIED`) | the differences that are right, each with its reason and the platforms it holds on |
| `Parity::Windowed`, `ShellExecute` | the same comparison for a windowed app, started as a desktop starts one |
| `tasks/mobile_parity.rb` and `MobileParity::IOS`, `::Android` | builds the phone probes and apps, runs them on the Simulator and emulators, reads their reports from the log, and compares them with `ruby main.rb` (the time zone app's, with `bundle exec ruby main.rb`) |
| `tasks/ruby_spec.rb`, `rake ruby_spec` | runs ruby/spec in a built app with the specs of its Ruby's source, and fails on any failure; a phone's run lists the failures the system forces on an app (`RubySpec::JUSTIFIED`) and the files it leaves out (`RubySpec::Phone::EXCLUDED`) |

## What a report holds

The probe reports facts a program could observe, such as its environment and what requiring `openssl` adds to it, its locale, which gems load (a development gem must, and a file the gemspec requires must), the gem folders RubyGems searches, what a child Ruby sees inside and outside the bundle, and, on a phone, whether `Thread.main` is the thread the process started on. A hash's order doesn't count in a comparison, and an array's does. The reference runs the same probe with the runtime's Ruby, from a person's plain environment, with the first UTF-8 locale the computer has. Where the runtime's ruby is Outfit's, the reference is Outfit's ruby as its release publishes it, whose `bin/ruby` is Outfit's and not the runtime's, so the check sees what a plain `ruby` does where the runtime's `bin/ruby` differs, as with no locale set.

An app built on a platform's copyleft runtime (ADR 111) is checked in the same way, with each project asking for that runtime in its `fledge.kdl` and the reference unpacked from the Ruby that runtime came from. That is Outfit's opt-in ruby where the platform takes Outfit's rubies, and the Ruby in the copyleft runtime's archive elsewhere. The default and copyleft runtimes of a platform can take different rubies, so a difference on one says nothing of the other, and each is checked against its own. CI runs the check on both runtimes of each glibc Linux and Windows platform, the platforms it builds a copyleft runtime for. The same justifications apply to both runtimes.

A phone's reference is chosen by the build of the phone's own Ruby (`Parity.for_phone`). Where the phone takes Outfit's ruby, as Android does, the reference is as it is for a desktop app: the desktop's runtime's reference, which is Outfit's desktop ruby of the same release, whose revision of Ruby is the phone's. Where Fledge builds the phone's Ruby, as it does for iOS, from ruby-build's Ruby pin, that is another revision than the desktop's Outfit ruby, so the reference is the archive `RubyArchive` builds from the pin (on Linux, `.github/scripts/ruby-archive.sh` builds it in an image, and on a Mac, `tasks/ruby_archive.rb` builds it on the Mac), so that the probe's `RUBY_DESCRIPTION` compares the same revision of Ruby on both sides.

The time zone app (`test/fixtures/time_zones`) reports another kind of fact, with no path in it: what `Time` answers for fixed instants under `TZ` set to a named zone, and what a gem written for the tests answers from zone rules kept as data files in its gem folder, which RubyGems finds as it finds `tzinfo-data`'s. Its reference is `bundle exec ruby main.rb` after a `bundle install` of its lockfile into a person's `GEM_HOME`, on a desktop and, for a phone, on the computer that runs its Simulator or emulator; the comparison takes both reports as they stand. No justification covers it.

## Justifications

A justification is for one fact: it lists the elements of the fact that may differ, the platforms it holds on, and why. Justifications combine element by element, never cover another element of their fact, and hold only where they're listed: a path spelled as Windows spells it is justified only in the run that spelled it, and a UTF-8 locale in place of C only when the environment named no locale. `test/parity_justified_test.rb` fails when an entry is added or widened, so that each new justification shows in a test's failure.

## ruby/spec

On a desktop, ruby/spec runs in a built app and nowhere else, over every directory of it, `optional` included, and any failure or error fails the check, as it would fail `make test-spec` for the Ruby. A run on a plain `ruby` to compare with would excuse an example that fails in both, and Outfit runs all of ruby/spec on each desktop ruby before it releases the ruby. No list of excused examples exists for a desktop: an example that fails in the app is a bug in Fledge or in the ruby. A phone's run is the same check with two lists, since a phone's system forbids an app some of what ruby/spec does: `RubySpec::JUSTIFIED` names the examples that may fail there, each with its reason, and `RubySpec::Phone::EXCLUDED` the files and examples that never run. Adding to either is the maintainer's decision, and `optional`, whose specs compile extensions, doesn't run on a phone.

The specs are the ones in the source of the Ruby revision the app's ruby is built from, `spec/ruby` and `spec/mspec`. Specs of another revision fail examples that the revision's own Ruby passes. For Outfit's rubies the source is the `outfit-ruby-source` pin, which the pin watch moves with the `outfit` pin to the revision that Outfit's SBOMs name (`PinWatch::SourceRevision`); for a phone, whose Ruby Fledge builds, it is the tarball its ruby pin names. The app stops before it runs a spec when its `RUBY_DESCRIPTION` doesn't hold the revision of its specs (`revision.txt`, `main.rb`), so stale specs can't return unnoticed.

Nothing says how many examples a ruby should run: each system's guards leave out another set, and a count recorded per platform would go stale with every move of the pin. What a run can leave out unseen is a spec file, so a directory passes only when MSpec loaded every `*_spec.rb` the directory holds. A guard that leaves out an example is the specification's own say, an error in a hook is an error, and a process that stops prints no totals.

## Traps

- **Normalize, don't loosen.** When two reports differ only by where the app is, the fix is in `Reports`' normalization of paths, longest first; a justification that allows any value hides real differences.
- **A phone's report arrives in pieces.** Logs split long lines, so `MobileParity` reassembles the report from log entries, launches the probe again when the log cut it short, and fails after a few tries.
- **A phone's log can lose an entry, and the app can't tell.** Android's liblog sends each entry to logd on a socket that doesn't block, and drops the entry when logd's queue is full (`logd_writer.cpp`, lines 185 to 202, at the tag android-16.0.0_r1). So ruby/spec's phone run doesn't report through the log: the app writes Ruby's description, the failures, and the totals to a file, and logs only that file's path. `RubySpec::Phone` reads the file from the Simulator or the emulator, and fails a run whose log has no path, whose file is empty, or whose failures don't add up to its totals. A second launch, as the probe gets, would suit a run of seconds, not one of half an hour.
- **Parity runs on each platform.** Its differences are platform-specific, so a justification for one platform proves nothing about another.

## What parity doesn't do

- Test an app's behavior: it checks that the app's Ruby is the Ruby its developer ran.
- Excuse a difference that could be closed. Only a difference Fledge can't remove gets a justification; any other is a bug in the runtime or the launcher.
