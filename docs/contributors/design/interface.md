# Interface: the command, fledge.kdl, and the app model

This part is everything a developer touches: the `fledge` command, the project's configuration file, and the model the rest of Fledge builds from, a project with its programs and their identities.

## Where the interface is described

The command line is described once, in the Usage spec, [`docs/reference/fledge.usage.kdl`](../../reference/fledge.usage.kdl): its commands, flags, arguments, defaults, help, and usage. `fledge` reads it when it runs, so the gem packages that one page of `docs/`, and `usage` renders, lints, and completes the same file.

| To | Run |
| - | - |
| build a desktop app | `fledge build [PATH]` |
| write a phone's project | `fledge ios project [PATH]`, `fledge android project [PATH]` |
| run a program on a Simulator or device | `fledge ios run [PATH]`, `fledge android run [PATH]` |
| compile, on a Mac, the gems of a Mac or iOS app, for builds elsewhere | `fledge vendor [PATH]`, `fledge ios vendor [PATH]` |
| lock or install a project's gems | `fledge bundle WORDS` |

The configuration file is described twice too. `Config` reads `fledge.kdl` (`Config::FILE`), and [`docs/reference/fledge-kdl.md`](../../reference/fledge-kdl.md) documents it for developers. In this document, the file and its entries go by that reference's names: `fledge.kdl`, and its nodes.

Each description is written in one place:

| What | Where | Read when fledge runs? |
| - | - | - |
| what the command accepts, its help, and its usage | `fledge.usage.kdl` | yes, by `CLI::CommandLine` |
| the settings the environment gives, their variables, order, types, and defaults | the `config` block of `fledge.usage.kdl` | yes, by `CLI::Settings` |
| what the configuration file accepts | `Config` and its value classes | yes |
| the configuration file, as a schema | `fledge-kdl.schema.kdl` | no: tools read it, and `test/fledge_kdl_schema_test.rb` holds it to what `fledge build` takes and to `fledge-kdl.md` (see [The schema](#the-schema)) |
| the configuration file, for developers | `fledge-kdl.md` | no; `test/kdl_examples_test.rb` fails when one of its examples, or another page's, is not KDL 2 or doesn't conform to the schema |

To add a flag to `fledge build`:

1. Declare it in `fledge.usage.kdl`, under `cmd "build"`, with a `help` for the short page and a `long_help` for the long one, and run `rake usage:lint`.
2. Give `CLI::Build::Options` a member of its name, and use it in `CLI::Build`, with a test. A refusal that usage-lib words badly gets its words in `CLI::CommandLine::Refusal`.

A new command is a `cmd` in the spec and an entry in `CLI::COMMANDS`, or, for one that hands its words to another program, in `CLI::HANDOFFS`; `test/command_line_test.rb` fails when the two differ, when a page is wider than 80 columns, or when an example of the spec is a line fledge refuses. A new configuration entry goes another way: its node in `Config::NODES`, or in the value class whose braces hold it, read with a test; its definition in `fledge-kdl.schema.kdl`; and its entry in `fledge-kdl.md`, with an example. The schema test fails until the three agree.

### Writing the spec's help

- **A paragraph is one line.** usage-lib keeps the spec's line breaks and wraps only a line that is too long, so a paragraph wrapped in the spec comes out ragged.
- **An example's command and header never wrap,** so each fits in 80 columns as written.
- **A `warning` or `note` of a flag prints between its help and its default,** so what they would say is a sentence of the help.
- **A command with no `after_long_help` ends its long page with its `after_help`,** which says to run `--help`, so each command has both.

## The command line's reader

`ferro-usage_lib` (setdef's [Ferro](https://github.com/setdef/Ferro), MIT) binds usage-lib, the library behind the usage CLI, so `fledge` accepts a line as `usage explain` does, and prints the help usage would. Like `ferro-kdl`, it comes from a git tag and compiles where Bundler installs it (see [The parser, and what it costs](#the-parser-and-what-it-costs)). It is built with its default features: keeping the help renderer alone made the stripped extension no more than 4% smaller on x64 Windows on 2026-12-21.

The options weighed:

- **ferro-usage_lib,** chosen: the spec is then the only description of the command line.
- **Fledge's parsers, held to the spec by a test that compared them with `usage explain`,** what Fledge had: two descriptions, and a help text that nothing held to either.

`CommandLine` asks `explain`, not `parse`: `parse` raises one class of error for a request for help and for a mistake, and `explain` answers which it was. Where the library differs from what fledge accepted, `CommandLine` keeps fledge's behavior: it prints help for a help flag anywhere before `--`, though the library stops at the first unknown flag before it, and refuses an empty value, which usage takes. `Refusal` writes each refusal from the word the library refused and the flags of the spec, since the library's sentences, such as `unexpected word: y`, don't say what to write.

### The schema

`fledge-kdl.schema.kdl` is the one machine-readable definition of what `fledge.kdl` takes, in KDL Schema 1.0.0, written by hand. `Config` doesn't read it: `fledge build` reads the file with `Config`, as before, and `test/fledge_kdl_schema_test.rb` holds the schema to `Config` and to the reference:

- **To what `fledge build` takes.** `FledgeKdlContract` (`test/support/fledge_kdl_contract.rb`) makes documents from the reference's examples: each example as it is, then, once for each part the schema defines, the first example that has it changed in that part: a node dropped, doubled, renamed, or annotated, a value or property dropped, added, or replaced by strings at the edges of the rules (`PROBES`, `EDGES`, and the example's value bent at either end). `KdlSchema` (`test/support/kdl_schema.rb`) judges each against the schema, and `Fledge::App.at` judges it in a project made for the case, since `App` checks the app's and the programs' names after `Config` reads them. The test fails when they differ, except for the kinds in `KNOWN`, each a rule between nodes or a fact about the project that KDL Schema can't state, and it fails when a kind in `KNOWN` no longer differs. A commit that makes `Config` take or refuse a value the schema doesn't fails the test, so it changes the schema too.
- **To `fledge-kdl.md`.** Every node and property of the schema is in one of the reference's examples, every name under a top-level node (a node, a property, a choice of value) is a code span or a heading in that node's section, or its row of the Identity table, and every name a table there lists in its first column is in the schema.

`KdlSchema` reads only the part of KDL Schema the schema uses, and refuses any other schema node, so a constraint added to the schema is never ignored by the test. Where KDL Schema 1.0.0 leaves a reading open, it reads as the schema's header says: a node definition with no `value`, `prop`, or `children` node takes none, a value matches each of its patterns, and a pattern is ECMAScript's, unanchored, so the patterns use only what Ruby and ECMAScript read alike (`KdlSchema::Pattern` refuses `.`, `\s`, `\w`, `\b`, and flags). A type annotation, which `Config::Document` refuses everywhere, is refused in the schema by `tag { pattern "(?!)" }` on every node, value, and property.

The options weighed:

- **A schema written by hand, held to `Config` by generated cases,** chosen: the schema is the definition a tool reads, and the cases find the differences that a reading of two descriptions by eye misses. It costs a schema reader in the tests, some 200 lines, since no maintained KDL Schema validator exists for Ruby (`kdl` 2.2.0 has none), and about 3 seconds of the unit tests for some 3,600 cases.
- **A schema generated from `Config`'s constants, with a test that the file is current:** `Config`'s rules are in its code, such as `Gem::Version.correct?` and `strip`, and not in data it could write out, so a generator would restate every rule by hand anyway, and a test that the file matches the generator's output proves nothing about what `fledge build` takes.
- **`Config` reading the schema to check the file:** the messages that name the node and say what to write are `Config`'s, the rules between nodes stay in code either way, and `fledge build` would load and interpret a schema on every build for checks it makes already.
- **A comparison of the schema with a list of valid and invalid documents written by hand:** the list covers what its writer thought of, and the cases made from the schema change every part it defines.

Only `App.at` judges a case, not a whole `fledge build`, which needs a runtime: what a build checks later, such as an icon's files, a name that matches a file of the runtime's, or Android's stricter identifier, depends on the project, the platform, or the runtime, and no schema of the file can state it.

## The pieces

| Piece | Role |
| - | - |
| `exe/fledge` | the executable: it runs `Fledge::CLI` on `ARGV` |
| `CLI` | runs what a line asks for: prints help or the version, or runs the entry of `COMMANDS` for the command, and turns a `UsageError` into status 2 with the command's usage |
| `CLI::CommandLine` | reads a line by the usage spec into an `Invocation`, a `Handoff`, a `Help`, or a `Version`, and writes help and usage |
| `CLI::Settings` | reads each setting from the environment, as the spec's `config` block describes it |
| `CLI::CommandLine::Mistake` | the `UsageError` of a refused line, with the command it reached |
| `CLI::CommandLine::Refusal` | why a line was refused, in fledge's words |
| `CLI::Build` | the desktop build, and, given a phone (`fledge ios project`), the phone's project: takes an `Options` value and drives the build ([architecture.md](architecture.md), "How a desktop build flows") |
| `CLI::Vendor` | `fledge vendor` and `fledge ios vendor`: takes an app's gems as far as a build does, its checks among them, and keeps what it compiled ([gems.md](gems.md#compiled-gems-kept-in-a-project)) |
| `CLI::Workshop` | what a command that makes an app's gems ready needs: this computer, the settings, and, from them, the runtimes, the gems, the compilers, and the work folder of one app |
| `CLI::BundleCommand` | `fledge bundle`: becomes the Bundler of the Ruby that runs fledge; see [fledge bundle](#fledge-bundle) |
| `CLI::Phone::Run` | runs a program on a phone: writes the project through `CLI::Build`, into `dist/test` or the folder given with `--out`, then hands it to `PhoneRun` ([phone-projects.md](phone-projects.md)) |
| `Config` | `fledge.kdl`, read and validated into values: `Config` itself, and `Config::Program`, `FileAssociation`, `Linux`, `Windows`, `Phone`, `Links`, `Packages`, and `InstallScripts` for its nested nodes |
| `App` | a project: its root, its name, its Gemfile, its `Config`, and its programs, each an `App::Program` with an entry and an `Identity` |
| `ProjectFiles`, `IgnoredFiles` | what of the project's folder ships, with the note a build prints of it, and what git ignores in a folder; see [What ships of a project](#what-ships-of-a-project) |
| `Identity` | how one program presents itself: name, kind, identifier, version, publisher, copyright, icon, descriptions, homepage, and file associations, with the gemspec's values as defaults (`Identity::GemspecDefaults`) |
| `Icon` | an icon's base path, which answers each system's file, and refuses a missing one with the sizes that system takes |
| `Platform`, `MobilePlatform` | where an app runs; see [Platforms](#platforms) |

## Exit statuses and messages

Every command returns its status rather than exiting, so the CLI can be tested in-process with its streams passed in. The statuses are the ones the Usage spec lists: 0 for success; 1 for a `Fledge::Error`, whose message is printed one line at a time, each prefixed with the command (`fledge build: `, `fledge ios project: `, `fledge android run: `); and 2 for a `UsageError`, printed with the usage of the command it is about. A phone's `run` returns the program's status when it is between 0 and 255, and 1 otherwise. `fledge bundle`'s status is Bundler's, since the process becomes Bundler's.

A bare `fledge` prints the short help to standard error and returns 2, as clap's `arg_required_else_help` does (`clap_builder` 4.5.26, `src/error/mod.rs`, `stream` and `exit_code`), which the Usage spec declares: a person who types `fledge` alone learns what it does, and a script that runs it by mistake fails. `-h` prints the short page and `--help` the long one, to standard output, wherever they come before `--`, since a person adds them to the end of a command line that went wrong (clig.dev, "Help"); `-V` and `--version` count only as the first argument, as Usage gives the version flags to the top-level command alone. `-v` stays free, since it means verbose to as many tools as version (clig.dev, "Arguments and flags").

A message is the developer's only guide when a build fails, so each says what is wrong in the developer's terms and what to do: which file, which value, the command to run, or the line to write. A build that wrote everything but [a setup program the app is too large for](desktop-apps.md#an-app-too-large-for-a-setup-program) also returns 1, since it lacks a file that the project asks for, after it prints the paths of the rest.

Parts below the CLI raise `Fledge::Error` with such a message, never a Ruby exception for a condition a developer can cause.

## fledge bundle

A developer with only the `fledge` app has its Ruby, and that Ruby's Bundler. `fledge bundle` replaces the process with that `bundle`, so Bundler reads the terminal, takes the signals, and sets the exit status.

The spec says that the command takes no help flag (`disable_help_flag`), and `CommandLine` hands on every word after such a command as it is, without asking usage-lib, since what to hand on is the rest of the line. The spec says what usage-lib would read too: with `unknown_flags="value"` and `double_dash="preserve"`, `ferro-usage_lib` 0.12.0 gives back `--help`, `--`, an empty word, and `-xyz` unchanged.

`GEM_HOME` and `GEM_PATH` are a folder of fledge's cache, for one Ruby ABI and platform. Without them, every gem a command installs, the Bundler that a lockfile lists included, would go into the app, and `gem clean`, `pristine`, or `uninstall` could change the app's gems. The options that lost:

- **`BUNDLE_PATH`:** a project's `.bundle/config` overrides it, and RubyGems, which `bundle exec gem install` runs, doesn't read it.
- **The developer's `GEM_HOME`:** a developer with no Ruby has none, and one with a Ruby has that Ruby's.
- **The app's gem folder on `GEM_PATH`, to reuse its gems:** `pristine` and `uninstall` then reach them.
- **The project's folder:** `vendor/bundle` in the project would be Fledge's choice of a project's layout, which is Bundler's `path` setting to make.

The variables of another Ruby are dropped, as a build drops them (`NativeBuild::SCRUBBED`), except Bundler's, which hold a developer's logins and settings.

### Locking a gem that no server has

A Fledge inside an app locks the app's gems for a new project, and some of them may be on no server. Fledge has no code for it: the app copies its `.gem` files into the project's `vendor/cache`, and Bundler finds them there ([Build an app from another app](../../how-to/build-from-an-app.md)). The guide's script then writes the SHA-256s of the app's `Gemfile.lock` in the project's, since a signed Mac app's `.gem` files [aren't the published ones](gems.md#gems-of-the-app-that-fledge-is-in).

It runs `bundle install --local` for the app's gems alone, and `bundle lock` once a person has added a gem. `bundle install` would hash the app's files, and stop at one that a server has with another SHA-256. `bundle lock` hashes none: it takes the server's SHA-256, and leaves empty that of a gem that the server lacks, which the app's `Gemfile.lock` has.

Before `install`, the script takes the app's SHA-256s out of a project's `Gemfile.lock`, since Bundler would check the app's signed files against them. It decides whether to run Bundler by what the lockfile holds as well as by its time: `install` writes it before it is done, so a run that failed or was killed leaves one that is newer than the `Gemfile`. A lockfile with every SHA-256 of the app's in place is a finished one.

The options that lost, the first three by trials with Bundler 4.1.4:

- **`bundle lock --local`,** for a project with no network: it doesn't look in `vendor/cache`.
- **Bundler's `cache_path` setting, at the app's gem folder:** it saves the copy, but `bundle install` without `--no-cache` deletes from that folder every gem that the project doesn't use.
- **The app's gems as a source of their own,** which Bundler's `mirror` setting sends to a `file:` index in the app: the app's bytes win over a server's. It takes an index, which a gem that Ruby doesn't carry writes, and Bundler then downloads the whole index of RubyGems.org too.
- **A gem server of Fledge's on the loopback interface:** `bundle lock` alone would take every platform's checksum from it, and nothing would be installed. It is a server and an index format to carry.
- **A Bundler plugin of Fledge's:** each project would have to install it, and its hooks would have to change what Bundler documents nowhere.
- **Deleting the lockfile before `install`:** it takes with it the platforms that a person added.
- **`disable_checksum_validation` for the `install`:** it turns a check off in a script that developers copy, and Bundler then records no SHA-256.
- **Giving a failed run's lockfile an old time:** a killed script doesn't get to do it.
- **Fledge writing the lockfile:** a second writer of Bundler's format, and [the lockfile is the truth](gems.md#the-lockfile-is-the-truth).

The guide's script gives `fledge bundle` an empty `XDG_CACHE_HOME`. In a cache that other projects share, Bundler takes a gem installed there before the one in `vendor/cache`, even another build of it, such as a compiled one from a server where the app has the source.

What the choice costs: the script changes lines that Bundler wrote, and Bundler installs every gem of the app once. `test/integration/fledge_app_test.rb` holds what the guide relies on that Bundler doesn't document: that `lock` resolves a gem from `vendor/cache` beside a server's, that `install` records the SHA-256 of the file it installed, and that `--redownload` has it do so again for a gem that is installed already.

## Reading fledge.kdl

`Config.load(root)` reads the project's configuration file, or returns `Config.none` when there is none. Reading is strict: an unknown node or property, a value of the wrong type, or a list where a single value belongs is an error that says which node is wrong and how to fix it, so that a typo fails the build instead of changing nothing. Each value class validates its node, and `Config` checks the rules between nodes: that installers and file associations need a windowed program, that an `msix` installer needs a publisher, and that `kind`, `identifier`, and `icon` move into `program` nodes once there are any.

The file is read in two steps. `Config::Document` parses the text as KDL 2 with the `ferro-kdl` gem into `Config::Node` values, and refuses what is not KDL 2, a file that is not UTF-8, and a type annotation, which nothing in the file takes. Then `Config` and its value classes ask each level's nodes (`Config::Nodes`) for what they take: a node of most names takes one value, and a second of the name is refused, since it would quietly undo the first; a node that takes a list (`installers`, `extensions`, `system-libraries`, and the rest) adds its values to the list each time it comes; and `program`, `file-association`, and `dependency` describe one thing each, as often as they come. A node's value classes stay the same Ruby values whatever the file's syntax, so nothing past `Config` knows the file is KDL.

A refusal names the node it refuses by its path, and says no line: `fledge.kdl: linux: deb-changelog must name a file in the project`, where each name before the node is a node whose braces hold it. A node whose name comes more than once under one parent is named by its first value as well, since the path alone would not say which of them: a `program` node by its entry (`program "bin/cli"`), a `file-association` by its name, a `dependency` by its package, and one that has no such value as "a `program` node with no entry". `Config::Node` holds the path (its `trail`, the nodes above it) and no line, and each message is the predicate that follows the path, so it reads as one sentence whatever the node. A KDL syntax error gives the file's path and the error the gem raises (`Ferro::Kdl::KdlError`), and no line: where in the file the parser stopped is the parser's to say, and code that turned the gem's byte spans into a line and a column would be Fledge's to carry, test, and keep in step with the gem. The UTF-8 refusal names the first line that is not UTF-8, which it finds by reading the text itself.

A project whose root holds a `fledge.yml`, the YAML file Fledge read before, is refused, naming the file and the reference: a build that ignored it would quietly lose the app's name, identifier, and installers, and one that read it would keep a second format to test and document for good. The file still marks a folder as a project's root (`App::MARKERS`), so that a lone script's `fledge.yml` is refused too, not passed over for a folder further up.

A `Config` holds what the file says, not defaults. Defaults that depend on more than the file, such as a name from the gemspec or the folder, are `App`'s and `Identity`'s to supply. Three kinds of accessor shape how other parts read it:

- **Per-system lists** (`system_libraries(system)`, `system_typelibs(os)`, `deb_depends(os)`, `rpm_depends(os)`) answer the platform's list, and an empty one on every other, so callers never test the platform themselves.
- **`opt_in_components?`, `shipped_libraries(os)`, and `visual_c_runtime`** answer what the project accepted in `accept-additional-license-obligations`: whether a build is on its platform's opt-in runtime, which macOS libraries it ships, and how a Windows app comes by Microsoft's DLLs (`"local"`, `"central"`, or none). The build and the `fledge.cfg` it writes ask these, and no part looks for the node or for a choice inside it.
- **`for_program`** narrows a project's `Config` to one listed program, with that program's identity in the top-level places, for a build of that program alone.

### The parser, and what it costs

`ferro-kdl` (setdef's [Ferro](https://github.com/setdef/Ferro), Apache-2.0) binds the `kdl` Rust crate, which reads KDL 2. No gem server holds it, so `Gemfile` takes it from one of Ferro's `ferro-kdl/v*` git tags, and Bundler compiles its Rust extension where it installs it, which needs Rust and libclang: `mise.toml` installs both on every system. The Fledge app that each release publishes (`tasks/fledge_app.rb`) carries `ferro-kdl` compiled when the release was built, so installing the app compiles nothing. The gem on RubyGems.org [holds that app too](project-tools.md#the-gem-on-rubygemsorg), so no developer's `Gemfile.lock` lists `ferro-kdl`.

The options weighed, against "a developer who installs Fledge compiles nothing" and a reader that refuses what is not KDL 2 without hanging or raising a Ruby exception:

- **`ferro-kdl`,** chosen. For the three inputs that issue #217 found the `kdl` gem 2.2.0 wrong on, it accepts a space or a comment after a block's closing brace, refuses a block comment with no end (pointing at the value before it, setdef/Ferro#414), and refuses a string that a backslash ends the text in. Its price is the compile, which lands on CI and the contributor, never on a person who installs the app, and a Gemfile entry that names a git tag.
- **The `kdl` gem (kdl-rb, MIT),** the one pure Ruby parser. Its gemspec takes `bigdecimal` `~> 3.1.6`, a C extension, and `base64` `~> 0.2.0`, where Ruby 4.1 bundles `bigdecimal` 4.x and `base64` 0.3.0, so Bundler compiled `bigdecimal` 3.1 beside the runtime's, and the three faults above were the gem's, which Fledge left to it. Lost to the faults, which a person met as a build that hangs or fails on valid KDL.
- **A KDL 2 reader of Fledge's own,** which would need no compiler: lost to "reuse before you build" (CONTRIBUTING.md, "Writing code"). KDL 2's strings, raw and multi-line strings, numbers, comments, and line continuations would be some hundreds of lines Fledge carries for good, against the specification's own tests.
- **YAML, which Ruby has,** lost before this: the redesigned interface is KDL.

`Config::Document` loads the gem with the first `fledge.kdl` it reads, so a build of a project with none runs on Ruby's standard library alone.

Revisit when `ferro-kdl` is on RubyGems.org with precompiled gems for the Ruby in Fledge's runtimes (setdef/Ferro#273 and #376), when `Gemfile` can take it from there.

### Why accept-additional-license-obligations is one top-level node of choices

`accept-additional-license-obligations` ([reference](../../reference/fledge-kdl.md#accept-additional-license-obligations)) holds every choice that adds to what a developer owes (ADR 111): the opt-in runtime and what comes only with it, the macOS libraries a build copies from the developer's computer, and Microsoft's Visual C++ DLLs copied from it. Each choice is a class of its own in `lib/fledge/config/` (`OptInComponents`, `Libraries`, `VisualCRuntime`) that reads its node, refuses its own older forms, and gives the line to write instead; `Config::AdditionalLicenseObligations` reads the node and the three of them, and `Config` answers the rest of `lib/` in its own questions. The options weighed in #270, and why each other one lost:

- **One node at the top level with each choice in braces,** chosen. What Fledge puts in an app because the project asked, and that asks more than a notice, has one place to be found, read back, and audited, and a project writes only the choices it accepts. A choice implies no other: shipping a library from the computer says nothing of the opt-in runtime. A node with no choice is refused, since it would say nothing the file doesn't say by leaving it out.
- **`#true` on the node, covering only the opt-in runtime,** which Fledge read before: a second kind of choice, such as a library, would need a node of its own, in a system's braces, where a reader of the file would not look for what the app owes. It is refused with the line to write.
- **A boolean node in `linux` and one in `windows`** (`copyleft-runtime`): a project would write one for each system, to choose what the project chooses once for every platform. It is refused wherever it is written, with the line to write.
- **Each choice in the braces of the system it is for** (`macos { carried-libraries }`, `windows { visual-c-runtime local }`): the same word, `visual-c-runtime`, meant a choice that ships Microsoft's files in one value and one that ships none in another, and a developer who wanted to know what the app owes would have to read every system's node. `windows { visual-c-runtime central }` stays, since it ships none; a project that writes both is refused.
- **A flag of `fledge build`:** a flag is for one run, and a CI job that forgot it would build an app on another runtime. A node and a flag would be two spellings to maintain, and a flag can be added later without breaking a project.
- **An environment variable:** it varies with the computer and not with the project, and an older Fledge would ignore it, where it refuses a node it doesn't know.
- **One node for each opt-in component:** CI builds one opt-in runtime for a platform, whole.
- **A choice of `copyleft` or `permissive`:** Outfit's rulings sort licenses into "both" and "opt-in only", which isn't the line between those words. Outfit rules CC-BY-2.5, the license of rdoc's icons, "opt-in only" (outfit-rb/build-tools' `docs/contributors/licensing.md`, read on 2026-12-13), and libfuse, under the LGPL, is in AppImage's runtime, which only an opt-in runtime holds. So neither word describes either runtime.

`ObligationsReport` reads the node back, in one block on standard error that `CLI::Build` prints after the gems compile and before the paths, as the note of what stayed out of a project's folder is (see [What a build says of them](#what-a-build-says-of-them)): the opt-in line from the runtime's SBOM, and a line for each library or DLL copied from the computer with where it came from and that its license is the developer's to check, since Fledge keeps no list of such licenses. `Config::AdditionalLicenseObligations` refuses the older forms before `Nodes#known` sees them, so that the message says what to write, where an unknown node's would read as a misspelling. A library's file name says which system it is for, and `Libraries` takes macOS's alone, refusing a Windows DLL or a Linux shared library with the ways that ship the gem on that system. Every platform has an opt-in runtime, so a build never takes the default runtime for a project that chose `opt-in-components`; a release that holds no opt-in runtime to download for the platform is `Runtimes`' to refuse, since which files a release holds is a fact of the release and not of the file. A build on an opt-in runtime that holds no component under a license Outfit rules "opt-in only" says so, so that the line never names none. The line that names the components reads them from the runtime's SBOM (`Sbom`), and from the SBOM of the ruby Outfit built that the runtime's refers to, where it has one, and `lib/` has no list of its own.

### Why ruby is a node with a repository and a release

- **`ruby "outfit-rb/builds" release="1.0.2"`,** chosen: an app's ruby is a fact of its project, the same for everyone who builds it, on every platform. Only Outfit's repositories are taken (ADR 113), and the value says which of the two.
- **A flag of `fledge build`, or an environment variable:** each is for one run or one computer, and a build that lacked it would take another ruby without a word.
- **`version="1.0.2"`:** beside `ruby`, it reads as a version of Ruby.
- **`v1.0.2`, `latest`, or a range:** two spellings of one release would have to be compared, and with the others the ruby would change with nobody changing the project.
- **The archive's SHA-256 in the file:** a project would list one for each platform and each runtime, and the release's `SHA256SUMS` is what Fledge checks its kits against too.

### Which options are in a system's node

An option is in a system's node (`linux`, `macos`, `windows`, `ios`, `android`) only when it describes something that only that system has, such as a `.deb`'s changelog or an MSIX package's publisher. Every other option is at the top level, and holds for every system it applies to, so that a developer says one thing once and finds each option in one place. `build` is at the top level, since every system that numbers its builds reads it (see [How each system reads the build](../../reference/fledge-kdl.md#how-each-system-reads-the-build)).

These options stay in a system's node, each judged by that rule:

| Options | Why they stay |
| - | - |
| `linux`: `system-libraries`, `system-typelibs` | Only a Linux app may rely on libraries that a distribution provides. The other systems have a fixed set, which Fledge knows. |
| `linux`: `deb-depends`, `deb-changelog` | They describe a `.deb`. |
| `linux`: `rpm-depends` | It describes an `.rpm`. The two lists stay apart since Debian and Fedora give one library's packages different names. |
| `macos`: `minimum-version`, `entitlements` | Only Fledge's Mac apps would read them. |
| `windows`: `visual-c-runtime central` | Only Windows has Microsoft's Visual C++ runtime. |
| `windows`: `msix` | It describes an MSIX package. |
| `ios` and `android`: `host` | Each is a folder of files for one tool's project, Xcode's or Gradle's. No folder serves both. |
| `android`: `host-libraries` | They come from the host's Gradle dependencies. |

## Resolving a project

`App.at(path)` does what a developer means by "build this":

- **The root** is the nearest folder at or above the path that holds a `Gemfile`, `gems.rb`, `fledge.kdl`, or a gemspec, searching no higher than a folder with `.git`. A root at the home folder is refused, since the app would ship it whole.
- **The gemspec,** when the root has exactly one, is loaded as Bundler loads it, after evaluating the Gemfile, for the defaults it gives: the name, version, authors, and executables. A gemspec with no Gemfile is refused, since Fledge ships only what Bundler locks.
- **The programs** are the file given, or for a folder its `main.rb` or the gemspec's one executable, or every `program` node when `fledge.kdl` has them. A file a `program` node lists builds that program alone.
- **Names** come from `fledge.kdl`, the gemspec, or the folder, camelized as Bundler names a gem's module, and are refused when some system's file names can't hold them.
- **The main program** is the windowed one, or else the first. It gives the app its installers and, on macOS, its bundle.

## What ships of a project

`ProjectFiles` walks the project for Assembly and the phones' projects, and leaves out what the [reference](../../reference/built-app.md#the-projects-files) lists. `IgnoredFiles` answers what git ignores there. Two rules shape both:

- **A file never ships because Fledge couldn't find out.** Where git is needed and can't answer, the build fails, and `CLI::Build` asks before it looks for a runtime, so that it fails before it compiles a gem.
- **Git's output is only compared.** Fledge walks the folder itself and looks each path up in what git listed, so nothing in a project's `.git`, or in a name git prints, becomes a path Fledge reads or writes. The note of what stayed out escapes a name that holds a character a terminal acts on.

The ways to learn what git ignores that were weighed:

- **`git ls-files --others --ignored --exclude-standard --directory -z`, once for each repository,** chosen: it is git's answer, with the index, every `.gitignore`, `info/exclude`, and the developer's excludes file in it, and it gives a wholly ignored folder as one name.
- **`git check-ignore --stdin`:** it gives the same answer, for every path of the project piped to it.
- **A reader of `.gitignore` in Ruby:** it would need no git, but it doesn't know the index, so it would leave out a file git tracks and a pattern matches, and it is a format Fledge would parse for good.
- **libgit2:** a gem to compile, for one question.

A project in no repository is read against an empty one that `IgnoredFiles` makes for the question, so that a copy without `.git`, as a container's build often has, keeps its `.env` out as the checkout does. Shipping everything there was the other choice, and it ships the files a `.gitignore` beside them lists, without a word. The price is a file that is tracked though a pattern matches it: git can't know that without the index, so such a copy leaves it out, and the build lists it. A repository that ignores the project's folder, such as one that keeps a home folder and ignores `*`, isn't the project's, so its project is read the same way.

The files an app can't start without, its programs, `Gemfile`, and lockfile, ship though git ignores them, since fledge knows of each from what the developer named, and an app without one is no app. The list stops there: which other ignored file an app reads is the developer's to say, with `ship-ignored`. Git isn't asked about a phone's `host` folder: the developer listed it in `fledge.kdl`, and a host can hold what a script fetched, as `test/fixtures/sdl_phone`'s does.

### Why ship-ignored is a list of paths

- **A list node named for what it does,** `ship-ignored "public/assets"`, chosen: it reads right with nobody's help, a list adds to itself as `fledge.kdl`'s other lists do, and KDL Schema can state all of it but whether the path exists.
- **`ignored-files`,** a noun as most nodes are: someone who wants `.env` kept out would write `ignored-files ".env"`, and ship it.
- **`include`,** Cargo's word: there it replaces git's rules, so `include "lib"` would be read as "only `lib`".
- **`artifacts`,** Hatch's word for the same list: in Fledge's documents and in CI, artifacts are what a build writes.
- **`extra-files` or `files`:** neither says what git has to do with it, and npm's `files` is the whole list of what ships.
- **A node with `include` and `exclude` in braces, or a switch that turns git's rules off:** `.gitignore` is the list of what stays out already, and a switch would ship the `.env` with the asset.
- **Patterns:** no node of `fledge.kdl` takes one, a folder's name covers a compiled file whose name differs by system, and a pattern that matches nothing looks the same as one whose files nobody built. Paths can become patterns later, and patterns can't become paths.

A path the project lacks fails the build, as a `program`'s does, and for the same reason. One that git doesn't ignore is accepted, unlike a `system-libraries` entry nothing needs: what git ignores differs between a developer's computer, with an excludes file of its own, and CI.

### What a build says of them

The note is one line on standard error when something stayed out or shipped on its own, and none otherwise, printed with the copy, after the gems compile, so that it stands just before the paths on standard output.

- **The names, the nearest first, ten at most, with what to do,** chosen: an app that lacks a file fails on someone else's computer, and the name is what connects that to this line. `clig.dev` asks for output that is brief on success, for telling a person what the command did where it isn't what they asked for, and for the next thing to run ("Output", "Saying (just) enough").
- **A count alone:** brief, and no one would learn from `3 files` that one was the app's stylesheet.
- **Every name:** a project with an editor's file in each folder would fill the screen, and `git status --ignored` lists them.
- **A warning, with the `warning:` prefix:** Fledge warns of what may be wrong, and this is what every project with a `.gitignore` gets.
- **A file that lists them in the app or beside it:** the person who gets the app would read the developer's file names.
- **Nothing:** a person who runs the app would be the first to learn that a file is missing.

## Platforms

`Platform` (the desktops) and `MobilePlatform` (`ios`, `android`) are different classes that answer one role, so `Bundle`, `AppGems`, and the linkage checks take either: `windows?`, `lockfile_names`, `force_ruby_platform?`, and `to_s`. Beyond that role they differ. A `Platform` answers for its OS, processor, archive format, executable names, and oldest macOS or glibc; `Platform.local` maps the running Ruby's `Gem::Platform` to one, and refuses a computer Fledge has no runtime for. A `MobilePlatform` answers which desktops can write its project and which build the app, and which gem platforms its extensions compile for.

A build is for `Platform.local`, or for the platform `--target` gives. `CrossBuild` holds the two platforms and answers what differs when they aren't the same: what the build refuses, which compiler the gems get (one that first refuses every gem that can't be compiled for the target here), and which installers are written. The rest of the build is given the target platform and never asks which computer it is on, so what a build for another platform can't do is written in one place. What differs by the target's system (the signing it takes, what of `fledge.kdl` only its computers can do, which gems it can't hold, and what to do then) is a class for each system, a `CrossBuild::Target`, so that a system is added in one file. A phone's command takes no `--target`, since its own word says the platform.

The refusals that need no download come first and all at once: the options, `fledge.kdl`, and what `Gemfile.lock` alone shows (`Bundle#check_locks`). That a gem needs compiling shows only in its `.gem` file, so those refusals come together after the gems are fetched, before anything compiles.

## Traps

- **What git lists has edges.** `IgnoredFiles` turns `core.fsmonitor` off, since a repository's configuration can name a program there that git would run; turns `core.longpaths` on, since Git for Windows passes over a path of more than 260 characters with a warning and success; compares names composed, since git on macOS gives them so and the disk may not; drops a folder that git lists only because all it holds is ignored; and asks `git check-ignore` first, since `git ls-files` fails in a folder git ignores.
- **A usage-lib parser reads one line,** so `CommandLine` makes one for each question it asks about a line.
- **A phone has its own command, not a word of `fledge build`'s.** The spec takes every operand of `fledge build` as a path, so a folder named `ios` builds as any other. A phone's name with no such folder is the `fledge build ios` of 0.17.0 and earlier: `CLI::Build` refuses it as a usage error that names `fledge ios project`.
- **The Ruby a build runs on must be the runtime's minor version.** `CLI::Build` compares `RUBY_VERSION` with the runtime's before it resolves a gem: a lockfile resolved on another Ruby, or a gem compiled for one, would not match the app's.
- **`--out` may not be the project.** The app copies the project, so an output inside it would copy earlier builds; `--out .` is refused, and `dist` is marked with a `CACHEDIR.TAG` so that it skips itself.
- **Arguments are values.** Command classes copy `argv` before parsing, and never change the caller's.
- **A short flag with its value attached is refused, so that an unknown flag is.** `fledge.usage.kdl` says `unknown_flags "error"`, since Fledge refuses `--bogus` where usage's default would bind it as a PATH. Under that setting usage-lib 7.6.0 reads `-ox` and `-o=x` as an unknown flag. Write `-o x` or `--out=x`.
- **A separate value that starts with a dash is a missing value.** `fledge build --out --sign x` is refused with a message that says `--out` lacks its folder, where getopt would take `--sign` as the folder and let a flag typed without its value swallow the next flag. A value that starts with a dash is written after `=`, as in `--out=./-x`.
- **A node carries no line, and Fledge asks for none.** A refusal names the node by its path (see "Reading fledge.kdl"), so a change that adds a node that comes more than once under one parent adds its identifying value to `Config::Node::IDENTIFIED`, or its refusals cannot say which of them they mean. The gemspec takes `ferro-kdl` `~> 0.6`, since Fledge reads the gem through `KdlDocument.parse_v2`, its nodes, entries, and values, and `KdlError`, which a 0.x release may change: a move of the tag in `Gemfile` runs the tests that read `fledge.kdl` first.
- **Fledge works around none of the gem's faults.** A person sees each fault as the gem raises it, after the file's path, with nothing Fledge adds.

## What this part doesn't do

- Read any configuration file but the project's. Every other setting comes from an environment variable that the Usage spec's `config` block describes, and `CLI::Settings` reads: where runtimes come from and whether they are checked, the cache folder, Windows' signing command, and the Android SDK and NDK. The parts below `lib/fledge/cli` take plain values, a folder, a mirror, or a flag, so that none of them needs the reader of the spec: the build of a runtime loads `runtimes.rb` with no gems installed.
- Prompt. Every input has a flag or a `fledge.kdl` node, so a build runs the same in a terminal and in CI.
