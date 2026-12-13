# Gems

This part turns a project's `Gemfile.lock` into the files of an app's gems, laid out as RubyGems and Bundler lay them out, compiled for the runtime's Ruby, and judged: every compiled file must be able to load on another computer of the platform. It ships exactly what `bundle exec` would set up there, and nothing a developer's Ruby installed.

## The pieces

| Piece | Role |
| - | - |
| `Bundle` | reads the Gemfile and lockfile into Bundler's definition, frozen, and answers which gems a platform gets, and the settings the app's `.bundle/config` carries |
| `Bundle::Selection` | walks the Gemfile's dependencies for a platform and groups, and picks each gem's best locked build as Bundler would |
| `Bundle::Sources` | turns each locked spec into a gem value by its source: `LockedGem` (a gem server), `GitGem`, or `PathGem` |
| `Bundle::GemspecLoads` | evaluates a gemspec in a child Ruby to record the project files its evaluation loaded |
| `AppGems` | drives the rest for one platform: packages, compilation, executables, problems, and the entries to write |
| `GemFetcher` | finds a `.gem` file whose SHA-256 matches the lockfile's, in the project's `vendor/cache`, RubyGems' caches, or Fledge's, or downloads it |
| `GitCheckout` | clones a git gem's repository into a cached bare mirror, and checks out the locked commit |
| `GemPackage`, `GitPackage`, `PathPackage` | one gem's files, in the layout `gem install` or Bundler gives it, and its problems |
| `GemFolder`, `GemFiles` | a git or path gem's folder, walked once without `.git`, its build output, and which of its files are judged and ship |
| `CompiledGem` | a package with what its build left: compiled files, extension files, and build info |
| `NativeBuild` | compiles packages with extensions, and writes gems' executables, by running scripts on the runtime's Ruby (`NativeBuild::RuntimeRuby`) |
| `NativeBuild::Floors`, `::Skipped`, `::BuiltFiles` | the oldest macOS, glibc, and libstdc++ a compiled file needs; extensions that built nothing; which built files ship |
| `Linkage`, `Linkage::Dyld` | judges whether each compiled file's needed libraries are provided where it will load |
| `Binary`, `Binary::Readers` | reads compiled files' needs, run paths, processors, and floors, with `objdump` or `llvm-readobj` |
| `CarriedLibraries` | copies listed macOS libraries into the app, and points the files that load them at the copies |
| `VisualCRuntime` | copies the Visual C++ runtime's DLLs, and the DLLs they need, from System32 |
| `GemWrapper` | writes a gem executable's wrapper for Android, as RubyGems writes it |

## The lockfile is the truth

Fledge never resolves. `Bundle` builds Bundler's definition with the lockfile frozen, so a Gemfile that moved past it fails in Bundler's words, and every gem that ships is the one the lockfile locks: from a server, checked against its entry in `CHECKSUMS`; from git, at the full revision locked; from a folder, at the version locked. The platform check accepts a lockfile that locks the platform, its generic form, or `ruby`. A Mac lockfile locked for another Darwin version is rewritten for the runtime's, as `bundle exec` would write it, and that rewritten lockfile ships in the app.

`Selection` follows Bundler's rules, not its code paths: dependencies of the requested groups, filtered by `platforms:` and `install_if`, each gem's best platform match, with the source build when a precompiled one's `required_ruby_version` excludes the runtime's Ruby. The groups are those Bundler's settings request (`without`, `with`, `only`), so development and test gems ship, as `bundle exec` sets them up, and the app's `.bundle/config` records the same settings for the launcher.

## Packages, and where their files go

Each package answers the same questions: its spec, whether it has extensions, its files, its problems, and the entries that install it under the runtime's gem folder. A server gem installs as `gem install` lays it out, with its spec in `specifications` and its `.gem` in `cache`; a git gem where Bundler keeps git gems (`bundler/gems/NAME-REVISION`); a path gem in the app's copy of the project, or, from outside the project, in `app/vendor/cache/NAME`, where Bundler looks for it. A gem the runtime already holds at the same version is the runtime's, and ships nothing.

A git or path gem ships its whole folder, since its Ruby can read any file there under `bundle exec`, less what a cleaner could take away without the app noticing: what `App::NEVER_SHIPPED` lists at the gem's top (`.git`, `.bundle`, `vendor/bundle`, `vendor/cache`), build output (a folder holding `CMakeCache.txt`, which CMake keeps at the top of each build tree, or a `CACHEDIR.TAG`), and the copies of a library the gem's compiled files load. A path gem's folder loses one thing more, [what git ignores there](#what-git-ignores-in-a-path-gem). Fledge can't tell which unlisted file a gem's Ruby reads, so nothing else stays out. Fledge leaves `NEVER_SHIPPED` out of a gem's folder as it does out of a project's, because Bundler's folders there are an installation for the developer's computer, which no gem's Ruby reads under `bundle exec`: the app's gems come from `Gemfile.lock`, and a path gem's `vendor/bundle` could ship a whole installed bundle and the developer's `.bundle/config`. Any other folder's name (`build`, `tmp`) says nothing certain of what it holds. Only the files the gemspec lists and those under its require paths are judged (`GemFiles`), so a repository's test fixtures, which link libraries on purpose, ship without refusing the gem.

### What git ignores in a path gem

A git gem's folder is a checkout Fledge makes, which holds only what git tracks. A path gem's is one somebody works in, as the project's is, so it holds the same `.env`, notes, and logs, and the app would hand them out.

- **Outside the project,** `IgnoredFiles` is asked in the gem's folder, and what git ignores there stays out, unless the gemspec says the gem has it (`GemFiles.named`: the files it lists, and those under its require paths, but not "everything", as a gemspec that lists nothing or requires from `.` would have it) or a compiled file loads it. `fledge.kdl` can't speak for a folder outside its project, and the gemspec is where the gem's developer already does. This gives up the rule that a path gem ships each file its Ruby could read under `bundle exec`: a gem that reads an ignored file its gemspec doesn't list loses it, and the build's note names the file. Shipping those folders whole, with a sentence about it in the documents, was the other choice, and it ships `../my-gem/.env` without a word.
- **Inside the project,** the gem is part of the project, so [the project's rules](interface.md#what-ships-of-a-project) say what of it ships, and `PathPackage` judges none of its files that git ignores, such as one the developer compiled for their Ruby. Its gemspec gives no way round those rules, since one that lists its files with a pattern, as the project's own often does, would bring a `.env` back. What Fledge knows the gem needs ships all the same: the files its build left, and the libraries its compiled files load (`AppGems#needs`), often under an ignored `tmp/`.

`GemFolder` walks the folder once, the first time it is asked, and reads a file's bytes the first time they are wanted, then keeps them: the linkage check, the libraries beside a gem's files, and the entries that ship all read the same bytes. A walk never enters `.git`, which can hold more than the rest of the folder, nor the other `NEVER_SHIPPED` folders at its top, so every question above and the copy a build compiles in see the folder without them.

On a phone, `AppGems` marks each extension's folder as built, so RubyGems loads the gem without a compiled file there, and leaves the compiling to [Phone projects](phone-projects.md).

## Compiling with the runtime's Ruby

`NativeBuild` unpacks the runtime into the work folder, writes a plan of jobs as JSON, and runs a script on the runtime's `ruby` that installs each gem with `Gem::Installer`, or builds a git or path gem's extensions with `Gem::Ext::Builder`, and writes back where each landed. The gems compile as `gem install` compiles them, with the runtime's `rbconfig`, headers, and libraries, so their compiled files link what the app has. Dependencies compile first, in order, so an extension that builds against another gem finds it.

The script's environment is the developer's minus `RUBY*`, `GEM_*`, `BUNDLE_*`, and `BUNDLER_*`, with `GEM_HOME` the work folder, the runtime's `pkgconfig` and headers first on the search paths and the developer's Ruby's taken off them, and `MACOSX_DEPLOYMENT_TARGET` set to the platform's oldest macOS. On Windows, the script puts RubyInstaller's MSYS2 toolchain on `PATH`, as `gem install` does. A second script writes each gem's executables with RubyGems' wrapper.

A git or path gem compiles in a copy of its folder (`GemFolder#copy_to`), since a build may need files the gemspec doesn't list, such as a submodule's sources. The copy leaves out `.git` and build output: CMake refuses to configure a build tree copied from elsewhere, and `gem install` builds with none there. The copy keeps each file's modification time, so that after the build, `BuiltFiles` tells what the build wrote by size and time, and reads only that; for a server gem it compares bytes, since `Gem::Installer` writes every file it unpacks. `BuiltFiles` keeps what the build left that the package didn't hold, so a gem whose build writes files outside its extension folder ships them where its Ruby looks, but of a build tree the build left, only what Ruby may load. A path gem inside the project keeps all of it, whatever git ignores there.

### The run paths of what compiled

mkmf links every extension with `-Wl,-rpath,$(libdir)` when the Ruby's `RbConfig` sets `RPATHFLAG`, as the Linux runtimes' Rubies do (#425), and `libdir` is the folder the build unpacked the runtime into. So each ELF file the build wrote, whether mkmf, a Rakefile, or cargo linked it, would ship that folder of the developer's computer in its RUNPATH, where the loader searches it first. `NativeBuild::RunPaths` rewrites the `built` and `extensions` entries of each `CompiledGem` before anything reads them, so the linkage and floors checks, the extensions folder's copy, and the shipped files all see the cleaned bytes. It keeps each entry that starts with `$ORIGIN` or `${ORIGIN}`, in order, and drops every other: absolute, and relative to the working directory, which depends on where the app runs. A file with none left keeps `$ORIGIN`, because the `patchelf` gem can't remove a tag, and `$ORIGIN` is the file's own folder.

`patchelf` is Homebrew's pure-Ruby gem (MIT, on `elftools`, MIT, which needs `bindata`, BSD-2-Clause, and `logger`), a runtime dependency of the fledge gem with no native extension. Its default saver, to write a value that isn't already in the string table, needs a new LOAD segment that it doesn't implement (`PatchELF::MM#new_load_method` raises `NotImplementedError`), and it did so on every small file LLVM's linker made. `RunPaths` uses its `patchelf_compatible` saver, which writes a shorter value over the old one in place as NixOS's `patchelf` does. The value is shorter than the old one except `$ORIGIN` for a RUNPATH shorter than seven characters, which that saver grows by resizing `.dynstr`. A file it can't read stops the build, naming the file, since shipping it unchanged would ship the path. `RunPaths` requires `patchelf` only when it rewrites a file, because `.github/scripts/fetch_pin.rb` loads `lib/` through `tasks/runtime_builder.rb` in CI's runtime build, which runs without the bundle and so without the gem. `test/library_load_test.rb` fails when loading `lib/` or `tasks/runtime_builder.rb` requires it.

Checked on 2026-12-12 on aarch64 Linux (the official `ruby` image, Ruby 4.1.0, with `RPATHFLAG` set as above): an extension that mkmf built had the RUNPATH `/usr/local/lib`; after `RunPaths` it had `$ORIGIN`, the file was the same size, and `require` loaded it. The same held for a file with an RPATH. Not checked: x86_64 Linux, a file whose relative entries stay beside absolute ones, loaded by a real Ruby, and files from a Rakefile or cargo.

On macOS, mkmf adds no `LC_RPATH`: the runtime's `rbconfig.rb` has `RPATHFLAG = ""` there (an arm64 macOS Ruby 4.1.0-dev from Fledge's download cache), and an extension that mkmf built with it had no `LC_RPATH` command in `objdump -p`. A Rakefile's or cargo's build could still add one, so `RunPaths` doesn't judge Mach-O files, which Fledge has no pure-Ruby tool to edit.

Options that lost:

- **Writing ELF editing for Fledge.** CONTRIBUTING's "Reuse before you build": a maintained gem does it, and every byte Fledge wrote would be code to maintain.
- **Clearing `RPATHFLAG` before mkmf loads.** It covers only mkmf's builds, not a Rakefile's or cargo's, and relies on `RUBYOPT` reaching every child process of the build.
- **Editing the runtime's `rbconfig.rb`.** It is a file of Outfit's. Changing it breaks the license audit's match with Outfit's SBOM and the parity check's `RbConfig`.
- **`patchelf`'s default saver.** It raised `NotImplementedError` on small files, as above.
- **Setting an empty RUNPATH** for a file with no relative folder. The gem lets a value be empty, but what loaders do with an empty RUNPATH wasn't checked, so `$ORIGIN` is the value that is certainly the file's own.

## Judging compiled files

Every compiled file the app's gems carry passes `Linkage` for the platform. A file for another processor or another system's loader is never judged, since it is never loaded. A needed library passes when the system provides it (a fixed list for each OS, and every DLL in `linkage/windows.yml`), the runtime ships it, the gem itself carries it, or `fledge.kdl` lists it (`system-libraries`, `carried-libraries`, `host-libraries`, `visual-c-runtime`). A git or path gem's compiled file may load a library from elsewhere in its folder (Lota's loads the libraries a task of its repository built under `tmp/`): `Linkage` takes the one the loader would, on macOS where dyld's run paths lead, on Linux the first in a folder the file's RUNPATH (or RPATH) lists, or else any of that name, which the gem's Ruby may load by its path first. The app carries the libraries taken, and leaves out the other files of their names. Everything else is a refusal, grouped one per file, with the `fledge.kdl` line that would allow it where one could. On macOS, `Linkage::Dyld` follows `@rpath` and `@loader_path` through the run paths of each file and of the files that load it, as dyld does, so a library the gem carries but no run path reaches is refused too.

`Floors` reads each file's oldest macOS (a refusal above the platform's) and newest glibc symbol (a warning above 2.28, and the figure `fledge.cfg` and a `.deb` record), and its newest `GLIBCXX` and `CXXABI` symbol versions. It warns above `Platform::LIBSTDCXX_MINIMUM`, `GLIBCXX_3.4.24` and `CXXABI_1.3.11`. Those are the newest versions auditwheel's manylinux_2_28 policy allows, the policy `Linkage`'s list of system libraries follows. openEuler 20.03 has glibc 2.28 and a libstdc++ with no newer version. Debian 10 and AlmaLinux 8 have `GLIBCXX_3.4.25`, so a file that needs it gets a warning although it loads there. Nothing records the libstdc++ need in the app or its `.deb`.

`Linkage#unused` refuses a listed library nothing needs, so `fledge.kdl` can't carry stale entries.

## Reading compiled files

`Binary` reads files' formats by their first bytes, then hands batches to the platform's reader: `objdump -p` for ELF and Mach-O on macOS and Linux, and on Windows the `llvm-readobj` that Windows runtimes carry in their tools folder. Each dialect module turns a tool's text into `Binary` values. Reading needs a tool, so a build whose gems hold compiled files needs `objdump` on macOS and Linux; one without needs nothing.

## Traps

- **Bundler is process state.** Everything here that evaluates a Gemfile does it inside `Bundle#at_project`, which sets and restores `BUNDLE_GEMFILE` and resets Bundler's settings and root around it. The fledge process is itself running under the developer's Bundler.
- **What a gemspec prints is not the build's output.** Gemfile and gemspec evaluations run inside `Evaluation.to_stderr`, which points standard output at standard error.
- **A cached file is not trusted by its name.** `GemFetcher` and `Download.save` check every file against its SHA-256, wherever it came from, and a downloaded file lands only once it matches.
- **Credentials stay with their host.** A gem server's login comes from Bundler's settings, goes only to that host (not to a redirect elsewhere), and never into a message.

## What this part doesn't do

- Resolve, update, or install gems for the developer's Ruby.
- Judge a gem by its license. A gem ships whatever its license and whatever its compiled files hold, as long as they can load.
- Use the gems the developer's Ruby installed. Every gem is installed again from its `.gem` file, checkout, or folder, so that what ships is what the lockfile locks, compiled for the app's Ruby.
