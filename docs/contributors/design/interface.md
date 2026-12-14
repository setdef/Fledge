# Interface: the command, fledge.kdl, and the app model

This part is everything a developer touches: the `fledge` command, the project's configuration file, and the model the rest of Fledge builds from, a project with its programs and their identities.

## Where the interface is described

The command line is described twice. The code runs it, and `fledge --help` prints it; the Usage spec, [`docs/reference/fledge.usage.kdl`](../../reference/fledge.usage.kdl), specifies the same command line for people and for `usage`:

| To | Run |
| - | - |
| build a desktop app | `fledge build [PATH]` |
| write a phone's project | `fledge ios project [PATH]`, `fledge android project [PATH]` |
| run a program on a Simulator or device | `fledge ios run [PATH]`, `fledge android run [PATH]` |

A build takes `-o`/`--out`, `--sign`, `--sign-command`, `--notarize`, and `--from`, a phone's `project` takes `-o`/`--out`, and its `run` `-o`/`--out` and `-d`/`--device`.

The configuration file is described twice too. `Config` reads `fledge.kdl` (`Config::FILE`), and [`docs/reference/fledge-kdl.md`](../../reference/fledge-kdl.md) documents it for developers. In this document, the file and its entries go by that reference's names: `fledge.kdl`, and its nodes.

Each description is written in one place:

| What | Where | Read when fledge runs? |
| - | - | - |
| what the command accepts, and what it does | each command class's `Options.parse` in `lib/fledge/cli`, and `CLI` for the commands themselves | yes: this is the interface |
| what `fledge --help` prints | the header comment of `exe/fledge`, between the `####` and `###` lines | yes, as text: `CLI#help` prints it, and `CLI#usage` its `SYNOPSIS` section |
| the command line, as a Usage spec | `fledge.usage.kdl` | no: people read it, and `usage` renders it, lints it, and makes completions from it; `rake usage:lint` lints it in the gate, and the contract test holds it to the parsers |
| what the configuration file accepts | `Config` and its value classes | yes |
| the configuration file, as a schema | `fledge-kdl.schema.kdl` | no: tools read it, and `test/fledge_kdl_schema_test.rb` holds it to what `fledge build` takes and to `fledge-kdl.md` (see [The schema](#the-schema)) |
| the configuration file, for developers | `fledge-kdl.md` | no; `test/kdl_examples_test.rb` fails when one of its examples, or another page's, is not KDL 2 or doesn't conform to the schema |

`fledge --help` prints the help header as it is written, so a change to the command line the code runs changes the header in the same commit; `test/cli_test.rb` checks that the header lists every platform, its archive, and each exit status.

Two tests hold the Usage spec to the code, with `usage` 7.4.1, which `mise.toml` pins:

- `test/integration/command_line_contract_test.rb` makes command lines from the spec: each command bare and with a word too many, each flag in each spelling, with a value and without one, repeated, out of place, and attached to its word, the flags of the other commands, the front of each name, and the spec's examples. It asks `usage explain` what each line binds, asks `CLI` in this process what the parsers read, and fails when they differ on whether the line is accepted, which command it runs, or what a flag or the PATH binds to. A refusal's wording is not compared. A change to the spec adds lines with no change to the test. The test fails where `usage` is not installed, since a skip would take a system out of what the tests cover, and `ci.yml`'s test jobs install it. `Exceptions` in `test/support/command_line_contract.rb` lists the kinds of line that differ on purpose, each with its reason, and the test fails when one no longer differs.
- `test/command_line_exit_codes_test.rb` compares the spec's `exit_code` nodes with what `CLI` returns, which `usage explain` cannot show.

Nothing checks `exe/fledge`'s help header against the spec, so a change to the command line changes it by hand. To add a flag to `fledge build`:

1. Parse it in `CLI::Build::Options`, with a test, and use it in `CLI::Build`.
2. Describe it in the help header of `exe/fledge`, so that `fledge --help` shows it.
3. Declare it in `fledge.usage.kdl`, under `cmd "build"`, and run `rake usage:lint`. The contract test fails until the spec and the parser agree, and `bin/check` runs the lint when a change touches the spec.

A new configuration entry goes the same way: its node in `Config::NODES`, or in the value class whose braces hold it, read with a test; its definition in `fledge-kdl.schema.kdl`; and its entry in `fledge-kdl.md`, with an example. The schema test fails until the three agree.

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
| `exe/fledge` | the executable: it runs `Fledge::CLI` on `ARGV`, and its header comment, between the `####` and `###` lines, is the help text `--help` prints |
| `CLI` | dispatches the first word to a command (`build`, or a phone's name), prints help and the version, and turns a `UsageError` into status 2 with the usage, naming the command its `command` names, or the one it ran |
| `CLI::Build` | the desktop build, and, given a phone (`fledge ios project`), the phone's project: parses its options into an `Options` value, then drives the build ([architecture.md](architecture.md), "How a desktop build flows") |
| `CLI::Phone` | a phone's command, one for each `MobilePlatform` in `CLI::COMMANDS`: dispatches its first word, `project` to `CLI::Build` with the phone, and `run` to `CLI::Phone::Run`, and names that command in a `UsageError` |
| `CLI::Phone::Run` | runs a program on a phone: writes the project through `CLI::Build`, into `dist/test` or the folder given with `--out`, then hands it to `PhoneRun` ([phone-projects.md](phone-projects.md)) |
| `Config` | `fledge.kdl`, read and validated into values: `Config` itself, and `Config::Program`, `FileAssociation`, `Linux`, `Windows`, and `Phone` for its nested nodes |
| `App` | a project: its root, its name, its Gemfile, its `Config`, and its programs, each an `App::Program` with an entry and an `Identity` |
| `ProjectFiles`, `IgnoredFiles` | what of the project's folder ships, with the note a build prints of it, and what git ignores in a folder; see [What ships of a project](#what-ships-of-a-project) |
| `Identity` | how one program presents itself: name, kind, identifier, version, publisher, copyright, icon, descriptions, homepage, and file associations, with the gemspec's values as defaults |
| `Icon` | an icon's base path, which answers each system's file, and refuses a missing one with the sizes that system takes |
| `Platform`, `MobilePlatform` | where an app runs; see [Platforms](#platforms) |

## Exit statuses and messages

Every command returns its status rather than exiting, so the CLI can be tested in-process with its streams passed in. The statuses are the ones both the help header and the Usage spec list: 0 for success; 1 for a `Fledge::Error`, whose message is printed one line at a time, each prefixed with the command (`fledge build: `, `fledge ios project: `, `fledge android run: `); and 2 for a `UsageError`, printed with the usage. A phone's `run` returns the program's status when it is between 0 and 255, and 1 otherwise.

A bare `fledge` prints the whole help to standard error and returns 2, as clap's `arg_required_else_help` does (`clap_builder` 4.5.26, `src/error/mod.rs`, `stream` and `exit_code`), which the Usage spec declares: a person who types `fledge` alone learns what it does, and a script that runs it by mistake fails. `-h` and `--help` print the help to standard output wherever they come before `--`, since a person adds them to the end of a command line that went wrong (clig.dev, "Help"); `-V` and `--version` count only as the first argument, as Usage gives the version flags to the top-level command alone. `-v` stays free, since it means verbose to as many tools as version (clig.dev, "Arguments and flags").

A message is the developer's only guide when a build fails, so each says what is wrong in the developer's terms and what to do: which file, which value, the command to run, or the line to write. Parts below the CLI raise `Fledge::Error` with such a message, never a Ruby exception for a condition a developer can cause.

## Reading fledge.kdl

`Config.load(root)` reads the project's configuration file, or returns `Config.none` when there is none. Reading is strict: an unknown node or property, a value of the wrong type, or a list where a single value belongs is an error that says which node is wrong and how to fix it, so that a typo fails the build instead of changing nothing. Each value class validates its node, and `Config` checks the rules between nodes: that installers and file associations need a windowed program, that an `msix` installer needs a publisher, and that `kind`, `identifier`, and `icon` move into `program` nodes once there are any.

The file is read in two steps. `Config::Document` parses the text as KDL 2 with the `kdl` gem into `Config::Node` values, and refuses what is not KDL 2, a file that is not UTF-8, and a type annotation, which nothing in the file takes. Then `Config` and its value classes ask each level's nodes (`Config::Nodes`) for what they take: a node of most names takes one value, and a second of the name is refused, since it would quietly undo the first; a node that takes a list (`installers`, `extensions`, `system-libraries`, and the rest) adds its values to the list each time it comes; and `program`, `file-association`, and `dependency` describe one thing each, as often as they come. A node's value classes stay the same Ruby values whatever the file's syntax, so nothing past `Config` knows the file is KDL.

A refusal names the node it refuses by its path, and says no line: `fledge.kdl: linux: deb-changelog must name a file in the project`, where each name before the node is a node whose braces hold it. A node whose name comes more than once under one parent is named by its first value as well, since the path alone would not say which of them: a `program` node by its entry (`program "bin/cli"`), a `file-association` by its name, a `dependency` by its package, and one that has no such value as "a `program` node with no entry". `Config::Node` holds the path (its `trail`, the nodes above it) and no line, and each message is the predicate that follows the path, so it reads as one sentence whatever the node. A line is for the file's text, not its nodes: a KDL syntax error keeps the line and column that the gem's own `KDL::ParseError` carries, and the UTF-8 refusal names the first line that is not UTF-8, which it finds by reading the text itself.

### The parser, and what it costs

The `kdl` gem (kdl-rb, MIT) is the one maintained KDL 2 parser for Ruby, and setdef's [Proof](https://github.com/setdef/Proof), [CrossLint](https://github.com/setdef/CrossLint), and [Alibi](https://github.com/setdef/Alibi) read their KDL with it. It is pure Ruby, but its gemspec, at 2.2.0 and on its main branch alike, takes `bigdecimal` `~> 3.1.6`, a C extension, and `base64` `~> 0.2.0`, where Ruby 4.1 bundles `bigdecimal` 4.0.1 and `base64` 0.3.0. So installing Fledge compiles `bigdecimal` 3.1, and a developer needs a C compiler to install Fledge at all, where before a compiler was needed only for a gem the app compiles; the READMEs and [Platforms](../../reference/platforms.md) say so. It also brings `racc`, which Ruby bundles, and `simpleidn`, which is pure Ruby. An app built with Fledge as one of its gems, for `--from`, carries all of them.

The options weighed:

- **The `kdl` gem,** chosen: maintained, its MIT license is the project's own, pinned in `Gemfile.lock` with its checksum, and the code Fledge adds is a call to `KDL.parse` and a refusal for what the gem raises (see "Traps"). Its price is the compile, and the faults of the gem that Fledge leaves to it.
- **A KDL 2 reader of Fledge's own,** which would need no compiler: lost to "reuse before you build" (CONTRIBUTING.md, "Writing code"). KDL 2's strings, raw and multi-line strings, numbers, comments, and line continuations would be some hundreds of lines Fledge carries for good, against the specification's own tests.
- **YAML, which Ruby has,** lost before this: the redesigned interface is KDL.

`Config::Document` loads the gem with the first `fledge.kdl` it reads, so a build of a project with none runs on Ruby's standard library alone. That spares no compile: the gemspec's dependency is installed with Fledge either way.

Revisit when a `kdl` release takes `bigdecimal` 4, which Ruby 4.1 has compiled already, or when the project decides that installing Fledge may not need a compiler.

A project whose root holds a `fledge.yml`, the YAML file Fledge read before, is refused, naming the file and the reference: a build that ignored it would quietly lose the app's name, identifier, and installers, and one that read it would keep a second format to test and document for good. The file still marks a folder as a project's root (`App::MARKERS`), so that a lone script's `fledge.yml` is refused too, not passed over for a folder further up.

A `Config` holds what the file says, not defaults. Defaults that depend on more than the file, such as a name from the gemspec or the folder, are `App`'s and `Identity`'s to supply. Three kinds of accessor shape how other parts read it:

- **Per-system lists** (`system_libraries(os)`, `system_typelibs(os)`, `deb_depends(os)`) answer the platform's list, and an empty one on every other, so callers never test the platform themselves.
- **`opt_in_runtime?(platform)`, `opt_in_components?`, `shipped_libraries(os)`, and `visual_c_runtime`** answer what the project accepted in `accept-additional-license-obligations`: whether a build for the platform is on its opt-in runtime, whether the project chose the components at all, which macOS libraries it ships, and how a Windows app comes by Microsoft's DLLs (`"local"`, `"central"`, or none). The build, the `fledge.cfg` it writes, and `--from` ask these, and no part looks for the node or for a choice inside it.
- **`for_program`** narrows a project's `Config` to one listed program, with that program's identity in the top-level places, for a build of that program alone.

### Why accept-additional-license-obligations is one top-level node of choices

`accept-additional-license-obligations` ([reference](../../reference/fledge-kdl.md#accept-additional-license-obligations)) holds every choice that adds to what a developer owes (ADR 111): the opt-in runtime and what comes only with it, the macOS libraries a build copies from the developer's computer, and Microsoft's Visual C++ DLLs copied from it. Each choice is a class of its own in `lib/fledge/config/` (`OptInComponents`, `Libraries`, `VisualCRuntime`) that reads its node, refuses its own older forms, and gives the line to write instead; `Config::AdditionalLicenseObligations` reads the node and the three of them, and `Config` answers the rest of `lib/` in its own questions. The options weighed in #270, and why each other one lost:

- **One node at the top level with each choice in braces,** chosen. What Fledge puts in an app because the project asked, and that asks more than a notice, has one place to be found, read back, and audited, and a project writes only the choices it accepts. A choice implies no other: shipping a library from the computer says nothing of the opt-in runtime. A node with no choice is refused, since it would say nothing the file doesn't say by leaving it out.
- **`#true` on the node, covering only the opt-in runtime,** which Fledge read before: a second kind of choice, such as a library, would need a node of its own, in a system's braces, where a reader of the file would not look for what the app owes. It is refused with the line to write.
- **A boolean node in `linux` and one in `windows`** (`copyleft-runtime`): a project would write one for each system that has an opt-in runtime and learn from a refusal that macOS, iOS, and Android have none. It is refused wherever it is written, with the line to write.
- **Each choice in the braces of the system it is for** (`macos { carried-libraries }`, `windows { visual-c-runtime local }`): the same word, `visual-c-runtime`, meant a choice that ships Microsoft's files in one value and one that ships none in another, and a developer who wanted to know what the app owes would have to read every system's node. `windows { visual-c-runtime central }` stays, since it ships none; a project that writes both is refused.
- **A flag of `fledge build`:** a flag is for one run, and a CI job that forgot it would build an app on another runtime. A node and a flag would be two spellings to maintain, and a flag can be added later without breaking a project.
- **An environment variable:** it varies with the computer and not with the project, and an older Fledge would ignore it, where it refuses a node it doesn't know.
- **One node for each opt-in component:** CI builds one opt-in runtime for a platform, whole.
- **A choice of `copyleft` or `permissive`:** Outfit's rulings sort licenses into "both" and "opt-in only", which isn't the line between those words. Outfit rules CC-BY-2.5, the license of rdoc's icons, "opt-in only" (outfit-rb/build-tools' `docs/contributors/licensing.md`, read on 2026-12-13), and libfuse, under the LGPL, is in AppImage's runtime, which only an opt-in runtime holds. So neither word describes either runtime.

`ObligationsReport` reads the node back, in one block on standard error that `CLI::Build` prints after the gems compile and before the paths, as the note of what stayed out of a project's folder is (see [What a build says of them](#what-a-build-says-of-them)): the opt-in line from the runtime's SBOM, and a line for each library or DLL copied from the computer with where it came from and that its license is the developer's to check, since Fledge keeps no list of such licenses. `Config::AdditionalLicenseObligations` refuses the older forms before `Nodes#known` sees them, so that the message says what to write, where an unknown node's would read as a misspelling. A library's file name says which system it is for, and `Libraries` takes macOS's alone, refusing a Windows DLL or a Linux shared library with the ways that ship the gem on that system. Which platforms have an opt-in runtime is one list, `Platform::OPT_IN_SYSTEMS`: a build for a platform of any other system takes its default runtime and says so (`ObligationsReport` says so), so a system that gains an opt-in runtime is added to that list, and to the runtime builder's. A platform that is on the list and whose release has no opt-in runtime to download is `Runtimes`' to refuse, since which files a release holds is a fact of the release and not of the file. The line that names the components reads them from the runtime's SBOM (`Sbom`), and from the SBOM of the ruby Outfit built that the runtime's refers to, where it has one, and `lib/` has no list of its own.

### Which options are in a system's node

An option is in a system's node (`macos`, `linux`, `windows`, `ios`, `android`) only when it describes something that only that system has, such as a `.deb`'s changelog or an MSIX package's publisher. Every other option is at the top level, and holds for every system it applies to, so that a developer says one thing once and finds each option in one place. `build` is at the top level, and `macos` no longer exists: it held only `build`, which macOS shares with the other systems that number their builds (see [How each system reads the build](../../reference/fledge-kdl.md#how-each-system-reads-the-build)). `Config::Build` refuses the older `macos` node with the `build` line to write.

These options stay in a system's node, each judged by that rule:

| Options | Why they stay |
| - | - |
| `linux`: `system-libraries`, `system-typelibs` | Only a Linux app may rely on libraries that a distribution provides. The other systems have a fixed set, which Fledge knows. |
| `linux`: `deb-depends`, `deb-changelog` | They describe a `.deb`. |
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

`Platform` (the desktops) and `MobilePlatform` (`ios`, `android`) are different classes that answer one role, so `Bundle`, `AppGems`, and the linkage checks take either: `windows?`, `lockfile_names`, `force_ruby_platform?`, and `to_s`. Beyond that role they differ. A `Platform` answers for its OS, processor, archive format, executable names, and oldest macOS or glibc; `Platform.local` maps the running Ruby's `Gem::Platform` to one, and refuses a computer Fledge has no runtime for. A `MobilePlatform` answers which desktops can write its project, and which gem platforms its extensions compile for.

The CLI never takes a desktop platform from the developer: a build is always `Platform.local`. The `--target` option of earlier versions is refused with that reason.

## Traps

- **What git lists has edges.** `IgnoredFiles` turns `core.fsmonitor` off, since a repository's configuration can name a program there that git would run; turns `core.longpaths` on, since Git for Windows passes over a path of more than 260 characters with a warning and success; compares names composed, since git on macOS gives them so and the disk may not; drops a folder that git lists only because all it holds is ignored; and asks `git check-ignore` first, since `git ls-files` fails in a folder git ignores.
- **A help header missing its markers or its `SYNOPSIS` is an error,** not an empty page: `CLI#help` and `CLI#usage` raise when they can't find them.
- **A phone has its own command, not a word of `fledge build`'s.** `CLI::Phone` hands `CLI::Build` the phone, and `CLI::Build::Options` reads every operand as a path, so a folder named `ios` builds as any other. A phone's name with no such folder is the `fledge build ios` of 0.17.0 and earlier: `CLI::Build` refuses it as a usage error that names `fledge ios project`.
- **The Ruby a build runs on must be the runtime's minor version.** `CLI::Build` compares `RUBY_VERSION` with the runtime's before it resolves a gem: a lockfile resolved on another Ruby, or a gem compiled for one, would not match the app's.
- **`--out` may not be the project.** The app copies the project, so an output inside it would copy earlier builds; `--out .` is refused, and `dist` is marked with a `CACHEDIR.TAG` so that it skips itself.
- **Arguments are values.** Command classes copy `argv` before parsing, and never change the caller's.
- **A short flag with its value attached is refused, so that an unknown flag is.** `fledge.usage.kdl` says `unknown_flags "error"`, since Fledge refuses `--bogus` where usage's default would bind it as a PATH. Under that setting usage 7.4.1 reads `-ox` and `-o=x` as `-o` and an unknown `-x`, though its grammar says an attached value binds, so usage and the parsers both refuse them. Write `-o x` or `--out=x`. When a `usage` release reads an attached value under `unknown_flags "error"`, the parsers can take `-ox` as getopt does, and the contract test then shows where they differ.
- **A separate value that starts with a dash is a missing value.** `fledge build --out --sign x` refuses the line with a message that says `--out` lacks its folder, as usage does, where getopt would take `--sign` as the folder and let a flag typed without its value swallow the next flag. Both parsers read a flag's value the same way, and `CLI::Phone::Run` hands the build its folder as `--out=DIR`, so that a folder whose name starts with a dash reaches it. A value that starts with a dash is written after `=`, as in `--out=./-x`. An empty value after `=` goes the other way: usage binds `--out=` to the empty string, and the parsers refuse it. The contract test lists that one difference.
- **The `kdl` gem's nodes carry no line, and Fledge asks for none.** A refusal names the node by its path (see "Reading fledge.kdl"), so a change that adds a node that comes more than once under one parent adds its identifying value to `Config::Node::IDENTIFIED`, or its refusals cannot say which of them they mean. The gemspec takes `kdl` `~> 2.2`, since Fledge reads the gem through `KDL.parse` and `KDL::ParseError`, which a 2.x release keeps.
- **Fledge works around none of the `kdl` gem's faults.** It reads the gem through `KDL.parse` alone, and a person sees each fault as the gem shows it: the gem refuses a space or a comment after a block's closing brace (`this is not KDL 2: ...`, with its own line and column), so a comment goes on a line of its own; a block comment with no end makes the gem's tokenizer read past the end of the text for ever, so a build of a project whose `fledge.kdl` has one waits until the person stops it; and a string that a backslash ends the text in raises a `TypeError` of Ruby's, which `Config::Document` turns into the refusal `this is not KDL 2: the kdl gem could not read it`, as it does for any other `StandardError` that is not a `KDL::ParseError`, since parts below the CLI raise `Fledge::Error` and never a Ruby exception for a condition a developer can cause. The faults are the gem's to fix, and issue #217 tracks them.

## What this part doesn't do

- Read any configuration file but the project's. Every other setting comes from an environment variable, and the Usage spec's `config` block lists the ones a developer sets: where runtimes come from and whether they are checked, the cache folder, Windows' signing command, and the Android SDK and NDK.
- Prompt. Every input has a flag or a `fledge.kdl` node, so a build runs the same in a terminal and in CI.
