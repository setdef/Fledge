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
| the configuration file, for developers | `fledge-kdl.md` | no; `test/kdl_examples_test.rb` fails when one of its examples, or another page's, is not KDL 2 or names a node `Config` does not know |

`fledge --help` prints the help header as it is written, so a change to the command line the code runs changes the header in the same commit; `test/cli_test.rb` checks that the header lists every platform, its archive, and each exit status.

Two tests hold the Usage spec to the code, with `usage` 7.4.1, which `mise.toml` pins:

- `test/integration/command_line_contract_test.rb` makes command lines from the spec: each command bare and with a word too many, each flag in each spelling, with a value and without one, repeated, out of place, and attached to its word, the flags of the other commands, the front of each name, and the spec's examples. It asks `usage explain` what each line binds, asks `CLI` in this process what the parsers read, and fails when they differ on whether the line is accepted, which command it runs, or what a flag or the PATH binds to. A refusal's wording is not compared. A change to the spec adds lines with no change to the test. The test fails where `usage` is not installed, since a skip would take a system out of what the tests cover, and `ci.yml`'s test jobs install it. `Exceptions` in `test/support/command_line_contract.rb` lists the kinds of line that differ on purpose, each with its reason, and the test fails when one no longer differs.
- `test/command_line_exit_codes_test.rb` compares the spec's `exit_code` nodes with what `CLI` returns, which `usage explain` cannot show.

Nothing checks `exe/fledge`'s help header against the spec, or `fledge-kdl.md` against `Config`, so a change to either interface changes them by hand. To add a flag to `fledge build`:

1. Parse it in `CLI::Build::Options`, with a test, and use it in `CLI::Build`.
2. Describe it in the help header of `exe/fledge`, so that `fledge --help` shows it.
3. Declare it in `fledge.usage.kdl`, under `cmd "build"`, and run `rake usage:lint`. The contract test fails until the spec and the parser agree, and `bin/check` runs the lint when a change touches the spec.

A new configuration entry goes the same way: its node in `Config::NODES`, or in the value class whose braces hold it, read with a test, then its entry in `fledge-kdl.md`.

No schema describes the file. A KDL Schema document would be read by no editor or tool that a developer runs, and the JSON Schema that described `fledge.yml` described YAML, which an editor's language server checked; for KDL, the strict reading, which names the node, is the check, and the reference is the description.

## The pieces

| Piece | Role |
| - | - |
| `exe/fledge` | the executable: it runs `Fledge::CLI` on `ARGV`, and its header comment, between the `####` and `###` lines, is the help text `--help` prints |
| `CLI` | dispatches the first word to a command (`build`, or a phone's name), prints help and the version, and turns a `UsageError` into status 2 with the usage, naming the command its `command` names, or the one it ran |
| `CLI::Build` | the desktop build, and, given a phone (`fledge ios project`), the phone's project: parses its options into an `Options` value, then drives the build ([architecture.md](architecture.md), "How a desktop build flows") |
| `CLI::Phone` | a phone's command, one for each `MobilePlatform` in `CLI::COMMANDS`: dispatches its first word, `project` to `CLI::Build` with the phone, and `run` to `CLI::Phone::Run`, and names that command in a `UsageError` |
| `CLI::Phone::Run` | runs a program on a phone: writes the project through `CLI::Build`, into `dist/test` or the folder given with `--out`, then hands it to `PhoneRun` ([phone-projects.md](phone-projects.md)) |
| `Config` | `fledge.kdl`, read and validated into values: `Config` itself, and `Config::Program`, `FileAssociation`, `Linux`, `Macos`, `Windows`, and `Phone` for its nested nodes |
| `App` | a project: its root, its name, its Gemfile, its `Config`, and its programs, each an `App::Program` with an entry and an `Identity` |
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

- **The `kdl` gem,** chosen: maintained, its MIT license is the project's own, pinned in `Gemfile.lock` with its checksum, and the code Fledge adds is a pass over the text and three workarounds, through the gem's public interface (`KDL.parse`, and `KDL::Tokenizer`), one of which is prepended to `KDL::Tokenizer` (see "Traps"). Its price is the compile.
- **A KDL 2 reader of Fledge's own,** which would need no compiler: lost to "reuse before you build" (CONTRIBUTING.md, "Writing code"). KDL 2's strings, raw and multi-line strings, numbers, comments, and line continuations would be some hundreds of lines Fledge carries for good, against the specification's own tests.
- **YAML, which Ruby has,** lost before this: the redesigned interface is KDL.

`Config::Document` loads the gem with the first `fledge.kdl` it reads, so a build of a project with none runs on Ruby's standard library alone, as Fledge's CI runs it in an old distribution's image with a Ruby that has no gems installed. That spares no compile: the gemspec's dependency is installed with Fledge either way.

Revisit when a `kdl` release takes `bigdecimal` 4, which Ruby 4.1 has compiled already, or when the project decides that installing Fledge may not need a compiler.

A project whose root holds a `fledge.yml`, the YAML file Fledge read before, is refused, naming the file and the reference: a build that ignored it would quietly lose the app's name, identifier, and installers, and one that read it would keep a second format to test and document for good. The file still marks a folder as a project's root (`App::MARKERS`), so that a lone script's `fledge.yml` is refused too, not passed over for a folder further up.

A `Config` holds what the file says, not defaults. Defaults that depend on more than the file, such as a name from the gemspec or the folder, are `App`'s and `Identity`'s to supply. Two kinds of accessor shape how other parts read it:

- **Per-system lists** (`system_libraries(os)`, `system_typelibs(os)`, `deb_depends(os)`, `carried_libraries(os)`) answer the platform's list, and an empty one on every other, so callers never test the platform themselves.
- **`for_program`** narrows a project's `Config` to one listed program, with that program's identity in the top-level places, for a build of that program alone.

## Resolving a project

`App.at(path)` does what a developer means by "build this":

- **The root** is the nearest folder at or above the path that holds a `Gemfile`, `gems.rb`, `fledge.kdl`, or a gemspec, searching no higher than a folder with `.git`. A root at the home folder is refused, since the app would ship it whole.
- **The gemspec,** when the root has exactly one, is loaded as Bundler loads it, after evaluating the Gemfile, for the defaults it gives: the name, version, authors, and executables. A gemspec with no Gemfile is refused, since Fledge ships only what Bundler locks.
- **The programs** are the file given, or for a folder its `main.rb` or the gemspec's one executable, or every `program` node when `fledge.kdl` has them. A file a `program` node lists builds that program alone.
- **Names** come from `fledge.kdl`, the gemspec, or the folder, camelized as Bundler names a gem's module, and are refused when some system's file names can't hold them.
- **The main program** is the windowed one, or else the first. It gives the app its installers and, on macOS, its bundle.

`App#entries` walks the project for Assembly, leaving out `NEVER_SHIPPED` (`.git`, `.bundle`, `vendor/bundle`, `vendor/cache`) and any folder a `CACHEDIR.TAG` marks, which is how earlier builds in `dist` stay out.

## Platforms

`Platform` (the desktops) and `MobilePlatform` (`ios`, `android`) are different classes that answer one role, so `Bundle`, `AppGems`, and the linkage checks take either: `windows?`, `lockfile_names`, `force_ruby_platform?`, and `to_s`. Beyond that role they differ. A `Platform` answers for its OS, processor, archive format, executable names, and oldest macOS or glibc; `Platform.local` maps the running Ruby's `Gem::Platform` to one, and refuses a computer Fledge has no runtime for. A `MobilePlatform` answers which desktops can write its project, and which gem platforms its extensions compile for.

The CLI never takes a desktop platform from the developer: a build is always `Platform.local`. The `--target` option of earlier versions is refused with that reason.

## Traps

- **A help header missing its markers or its `SYNOPSIS` is an error,** not an empty page: `CLI#help` and `CLI#usage` raise when they can't find them.
- **A phone has its own command, not a word of `fledge build`'s.** `CLI::Phone` hands `CLI::Build` the phone, and `CLI::Build::Options` reads every operand as a path, so a folder named `ios` builds as any other. A phone's name with no such folder is the `fledge build ios` of 0.17.0 and earlier: `CLI::Build` refuses it as a usage error that names `fledge ios project`.
- **The Ruby a build runs on must be the runtime's minor version.** `CLI::Build` compares `RUBY_VERSION` with the runtime's before it resolves a gem: a lockfile resolved on another Ruby, or a gem compiled for one, would not match the app's.
- **`--out` may not be the project.** The app copies the project, so an output inside it would copy earlier builds; `--out .` is refused, and `dist` is marked with a `CACHEDIR.TAG` so that it skips itself.
- **Arguments are values.** Command classes copy `argv` before parsing, and never change the caller's.
- **A short flag with its value attached is refused, so that an unknown flag is.** `fledge.usage.kdl` says `unknown_flags "error"`, since Fledge refuses `--bogus` where usage's default would bind it as a PATH. Under that setting usage 7.4.1 reads `-ox` and `-o=x` as `-o` and an unknown `-x`, though its grammar says an attached value binds, so usage and the parsers both refuse them. Write `-o x` or `--out=x`. When a `usage` release reads an attached value under `unknown_flags "error"`, the parsers can take `-ox` as getopt does, and the contract test then shows where they differ.
- **A separate value that starts with a dash is a missing value.** `fledge build --out --sign x` refuses the line with a message that says `--out` lacks its folder, as usage does, where getopt would take `--sign` as the folder and let a flag typed without its value swallow the next flag. Both parsers read a flag's value the same way, and `CLI::Phone::Run` hands the build its folder as `--out=DIR`, so that a folder whose name starts with a dash reaches it. A value that starts with a dash is written after `=`, as in `--out=./-x`. An empty value after `=` goes the other way: usage binds `--out=` to the empty string, and the parsers refuse it. The contract test lists that one difference.
- **The `kdl` gem's nodes carry no line, and Fledge asks for none.** A refusal names the node by its path (see "Reading fledge.kdl"), so a change that adds a node that comes more than once under one parent adds its identifying value to `Config::Node::IDENTIFIED`, or its refusals cannot say which of them they mean. The gemspec takes `kdl` `~> 2.2`, since Fledge reads the gem through `KDL.parse`, `KDL::Tokenizer`, and `KDL::ParseError`, which a 2.x release keeps.
- **The `kdl` gem 2.2.0 gets three things wrong,** and `Config::Document` reads each as KDL 2 does: it refuses a space or a comment after a block's closing brace, so `Config::Document::Mender` reads the text once with the gem's tokenizer and drops that space before the end of the node; inside a block comment with no end its tokenizer reads past the end of the text for ever, so `Config::Document::EndOfText`, prepended to `KDL::Tokenizer` itself, refuses a read more than a few characters past the end; and a string that a backslash ends the text in raises a `TypeError` of Ruby's, which the reader turns into a refusal at the last line. `test/config_document_test.rb` holds each. The guard comes from setdef's [Proof](https://github.com/setdef/Proof) (`lib/proof/kdl_lines/end_of_text.rb`), which prepends it the same way. It goes on the gem's class and not on a tokenizer subclass of Fledge's, because the gem builds a tokenizer of its own for a line continuation (`\`), which a subclass never sees, so that a block comment with no end after a continuation would still be read for ever. The guard is prepended with the first `fledge.kdl` read, like the gem's load, so a build of a project with none changes nothing. Revisit each when a `kdl` release fixes it.

## What this part doesn't do

- Read any configuration file but the project's. Every other setting comes from an environment variable, and the Usage spec's `config` block lists the ones a developer sets: where runtimes come from and whether they are checked, the cache folder, Windows' signing command, and the Android SDK and NDK.
- Prompt. Every input has a flag or a `fledge.kdl` node, so a build runs the same in a terminal and in CI.
