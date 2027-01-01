# Gems

This part turns a project's `Gemfile.lock` into the files of an app's gems, laid out as RubyGems and Bundler lay them out, compiled for the runtime's Ruby, and judged: every compiled file must be able to load on another computer of the platform. It ships the gems [the app's groups](#the-apps-groups) reach there, and nothing a developer's Ruby installed.

## The pieces

| Piece | Role |
| - | - |
| `Bundle` | reads the Gemfile and lockfile into Bundler's definition, frozen, and answers which gems a platform gets, and the settings the app's `.bundle/config` carries |
| `Bundle::Groups` | chooses the groups an app sets up and leaves out, and writes them as the app's Bundler settings |
| `Bundle::Selection` | walks the Gemfile's dependencies for a platform and groups, and picks each gem's best locked build as Bundler would |
| `Bundle::Sources` | turns each locked spec into a gem value by its source: `LockedGem` (a gem server), `GitGem`, or `PathGem` |
| `Bundle::GemspecLoads` | evaluates a gemspec in a child Ruby to record the project files its evaluation loaded |
| `CarriedVersions` | says, over a failure about a gem that the runtime carries at another version than the locked one, how to lock the carried one |
| `AppGems` | drives the rest for one platform: packages, compilation, executables, problems, and the entries to write |
| `AppGems::WholeApps` | words what a build says of a gem that Fledge wrote for an app ([Gems that hold an app](#gems-that-hold-an-app)) |
| `GemFetcher` | finds a `.gem` file whose SHA-256 matches the lockfile's, in the project's `vendor/cache`, RubyGems' caches, or Fledge's, or takes that of the app that Fledge is in, or downloads it |
| `GitCheckout` | clones a git gem's repository into a cached bare mirror, and checks out the locked commit |
| `GemPackage`, `GitPackage`, `PathPackage` | one gem's files, in the layout `gem install` or Bundler gives it, and its problems |
| `PackedGems` | which `.gem` files of Ruby's gems a runtime has beside the same gems unpacked ([One copy of each gem](#one-copy-of-each-gem)) |
| `GemFolder`, `GemFiles` | a git or path gem's folder, walked once without `.git`, its build output, and which of its files are judged and ship |
| `CompiledGem` | a package with what its build left: compiled files and extension files |
| `GemDependencies` | the app's gems that others need when they run, at any depth, whose code a build may require |
| `NativeBuild` | compiles packages with extensions, by running a script on the runtime's Ruby (`NativeBuild::RuntimeRuby`) |
| `NativeBuild::Plan` | the gems that a build installs or compiles, in order, and the job of each that the script does |
| `NativeBuild::CrossRuby`, `::TargetRuby`, `::CrossTools`, `::Sought` | the same script on the same Ruby, for another platform: the environment it runs in, what each Ruby loads first, the compilers, and what is said of the libraries a gem looked for ([Compiling for another platform](#compiling-for-another-platform)) |
| `LlvmMingw`, `LinuxSystemFiles` | download and unpack llvm-mingw, and the files of a Linux that a gem compiles against, once for a cache |
| `NativeBuild::Toolchain` | after a failed build, says whether the C compiler and `make` run, and on macOS and Linux what to install when one doesn't |
| `NativeBuild::SystemToolchain`, `::Msys2Toolchain` | what this computer compiles gems with, on macOS and Linux and on Windows: whether it can, and what to say when a gem fails ([What a Windows computer lacks](#what-a-windows-computer-lacks)) |
| `NativeBuild::Msys2Packages` | which packages of MSYS2 a build or a gem takes, and which of them are missing |
| `VendoredGems` | finds, among gems compiled earlier, those that do for a build, and says why it passes over another ([Compiled gems kept in a project](#compiled-gems-kept-in-a-project)) |
| `VendoredGems::Folder` | the compiled gems a project keeps in `vendor/fledge`, a file for each |
| `VendoredGems::Origin`, `VendoredGems::Record` | what a gem was compiled from and for, and one gem's file |
| `VendoredGems::Layout` | whether such a file holds what a build leaves for its platform, and nothing else |
| `VendoredGems::Desktop`, `VendoredGems::Compiler` | a Mac app's kept gems as `CompiledGem`s, and what stands in for `NativeBuild` on a Mac |
| `VendoredGems::Manifest`, `VendoredGems::Manifests` | where an app has the compiled files of a gem, and what they were compiled from, for the Fledge in it |
| `AppAround`, and its `Gems`, `Checkouts`, and `Compiler` | the app that Fledge is in: what it has for another app, and what stands in for `NativeBuild` and `GitCheckout` there ([Gems of the app that Fledge is in](#gems-of-the-app-that-fledge-is-in)) |
| `VendoredGems::Phone`, `VendoredGems::PhoneExtensions` | an iOS app's kept gems as `MobileExtensions::GemBuild`s, and what stands in for `MobileExtensions` |
| `RunPaths` | takes every run path that isn't relative to the file out of the files an app's gems carry in its system's format (ELF or Mach-O), and out of the libraries a Mac app ships |
| `HiddenFolders` | writes over the paths of the computer that compiled a gem for macOS or iOS ([The folders of the computer that compiles](#the-folders-of-the-computer-that-compiles)) |
| `MachoEdit` | changes a Mach-O file with ruby-macho and signs it ad hoc |
| `LinuxFloor` | the oldest Linux a runtime's apps run on: its glibc, the libstdc++ every Linux with that glibc has, and a distribution to build on |
| `NativeBuild::Floors`, `::Skipped`, `::BuiltFiles` | the oldest macOS, glibc, and libstdc++ a compiled file needs; extensions that built nothing; which built files ship |
| `NativeBuild::CargoHost` | what Cargo built for the computer that compiles, which doesn't ship ([What Cargo builds to run](#what-cargo-builds-to-run)) |
| `Linkage`, `Linkage::Dyld` | judges whether each compiled file's needed libraries are provided where it will load |
| `Linkage::System` | what every computer with a system provides, from the lists that Python's wheels go by, and the NDK's |
| `Linkage::GemBinaries` | the compiled files of one gem that the app could load, read before any gem is judged |
| `Linkage::AnotherRubysFiles` | which of a gem's compiled files are for another Ruby than the app's |
| `Linkage::LoadedLibraries` | the libraries of some gems, by the name under which a system's loader finds one that a process has loaded |
| `Linkage::NothingLoaded` | the same for a program that a gem carries, whose process has loaded nothing |
| `Linkage::Refusals` | words what a build tells of a file that would not load, for each way that `Linkage` finds |
| `Linkage::BorrowableRefusals` | words the same for a library that a dependency could have provided, and says so |
| `Linkage::PassedOver`, `Linkage::PassedOverRefusals` | a dependency's library that has the needed file name and doesn't count, and the words that say why |
| `Linkage::DllsToLoad` | which DLLs of a Windows app's gems have to be loaded before their extensions, and the warning that lists them |
| `Binary`, `Binary::Elf`, `Binary::Macho`, `Binary::Pe`, `Binary::Pe::Image`, `PortableExecutable` | reads compiled files' needs, run paths, processors, and floors |
| `ShippedLibraries` | copies listed macOS libraries into the app, found with the run paths the gems' files came with, and points the files that load them at the copies |
| `VisualCRuntime` | copies the Visual C++ runtime's DLLs, and the DLLs they need, from System32 |
| `GemExecutables`, `GemWrapper` | write the gems' executables as the app's RubyGems writes them, without running its Ruby ([Executables](#executables)) |

## The lockfile is the truth

Fledge never resolves. `Bundle` builds Bundler's definition with the lockfile frozen, so a Gemfile that moved past it fails in Bundler's words, and every gem that ships is the one the lockfile locks: from a server, checked against its entry in `CHECKSUMS`; from git, at the full revision locked; from a folder, at the version locked. The platform check accepts a lockfile that locks the platform, its generic form, or `ruby`. A Mac lockfile locked for another Darwin version is rewritten for the runtime's, as `bundle exec` would write it, and that rewritten lockfile ships in the app.

`Selection` follows Bundler's rules, not its code paths: dependencies of the requested groups, filtered by `platforms:` and `install_if`, each gem's best platform match, with the source build when a precompiled one's `required_ruby_version` excludes the runtime's Ruby. The groups are [the app's](#the-apps-groups).

## The app's groups

An app stands where a `.gem` stands: it is how a Ruby program reaches the people who run it. So it gets what `gem install` gives them, the default group, not every group `bundle exec` sets up in the developer's project, and Bundler's settings add to that or replace it. `Bundle::Groups` takes the groups Bundler would set up under those settings, and, unless `only` lists groups, keeps the default one and those `with` lists. A program that needs a gem of another group differs from `bundle exec` ([Differences](../../reference/differences.md#gem-groups)), so [Parity](parity.md)'s gem-shaped app lists its `development` group in `with`.

No gem is an exception, [Fledge's gem on RubyGems.org](https://github.com/setdef/Fledge/issues/675) included. It holds the whole Fledge app, a second Ruby included, so an app that has it is much larger. But an app gets what `gem install` gives, and `gem install` gives Fledge's gem to whoever installs a gem that depends on it. Leaving it out would have the app's Bundler look for a gem that the `Gemfile` asks for.

The app's Bundler has to set up the same groups, or it asks for a gem the app lacks. Every group left out is listed in the app's `without`, and the developer's `with` and `only` are written as they are. An extension compiles with the app's gems alone, so a build tool in a left-out group isn't there for it, as `gem install` doesn't install development dependencies.

Options that lost:

- **Leaving out `development` and `test` by name,** as Warbler and truby do: a group with any other name, such as `check`, would still ship.
- **Shipping what the program loads,** as OCRAN and PyInstaller do: Ruby reaches a `require` only when the program runs it, so a gem one run doesn't load would be missing.
- **A setting of Fledge's for the groups,** a second copy of Bundler's `with`, `without`, and `only`.
- **The shipped groups as the app's `only`:** an empty `only` limits nothing, so it can't say that no group ships.
- **The app's groups for the program, and every group for the build of extensions:** the build would compile against gems the app lacks, and would need two selections of gems.

### Gems that hold an app

A developer can take a gem that Fledge wrote for an app for the library of the same project. `AppGems` warns of each one it gets, once it has read every gem and before it compiles any, so that the warning is there when a compile fails too. `AppGems#for` gives the warning to a block for that reason: what `AppGems#warnings` has is known only after the compile.

`Packages::Placeholder` says which gems they are, since it is also what puts the sign in them ([Packages](desktop-apps.md#the-sign-of-a-gem-that-holds-an-app)). `Bundle#dependents` says which gems brought one, from the lockfile, because a gem in the project that has nothing to build is in no package.

Options that lost:

- **A refusal.** An app may run the gem's commands, and nothing in the files shows whether its Ruby requires the library.
- **The gem left out of the app.** The app's Bundler would look for a gem that the `Gemfile` asks for.
- **A line among `AppGems#warnings`.** They come after the compile.

## Packages, and where their files go

Each package answers the same questions: its spec, whether it has extensions, its files, its problems, and the entries that install it under the runtime's gem folder. A server gem installs as `gem install` lays it out, with its spec in `specifications`, but [without its `.gem`](#one-copy-of-each-gem); a git gem where Bundler keeps git gems (`bundler/gems/NAME-REVISION`); a path gem in the app's copy of the project, or, from outside the project, in `app/vendor/cache/NAME`, where Bundler looks for it. A gem the runtime already holds at the same version is the runtime's, and ships nothing.

A git or path gem ships its whole folder, since its Ruby can read any file there under `bundle exec`, less what a cleaner could take away without the app noticing: what `App::NEVER_SHIPPED` lists at the gem's top (`.git`, `.bundle`, `vendor/bundle`, `vendor/cache`, `vendor/fledge`), build output (a folder holding `CMakeCache.txt`, which CMake keeps at the top of each build tree, or a `CACHEDIR.TAG`), and the copies of a library the gem's compiled files load. A path gem's folder loses one thing more, [what git ignores there](#what-git-ignores-in-a-path-gem). Fledge can't tell which unlisted file a gem's Ruby reads, so nothing else stays out. Fledge leaves `NEVER_SHIPPED` out of a gem's folder as it does out of a project's, because Bundler's folders there are an installation for the developer's computer, which no gem's Ruby reads under `bundle exec`: the app's gems come from `Gemfile.lock`, and a path gem's `vendor/bundle` could ship a whole installed bundle and the developer's `.bundle/config`. Any other folder's name (`build`, `tmp`) says nothing certain of what it holds. Only the files the gemspec lists and those under its require paths are judged (`GemFiles`), so a repository's test fixtures, which link libraries on purpose, ship without refusing the gem.

### One copy of each gem

`gem install` leaves each gem's `.gem` file in `cache`, and installing Ruby leaves those of the gems that it carries. Nobody who runs an app reads them, so an app has none. Only an app with `build-tools` has them, for the apps that it makes: `GemFetcher` takes them there, and the app's program copies them into a project for Bundler.

The files of the project's gems and of Ruby's stop in different places, each where a build already sorts out what the app gets:

- **The project's never become entries.** `GemPackage#entries` has no `.gem`, and `CLI::Build` adds `AppGems#gem_files` for an app with `build-tools`, beside the manifests, which are for the same Fledge.
- **Ruby's stay behind as the runtime becomes the app,** in `Assembly::RuntimeFolder#move_into`, as what compiles gems does, and in `MobileProject#build`. The runtime has them, since an app with `build-tools` gets them from there, the license audit reads inside them, and Outfit's bill of materials lists them. `PackedGems` tells which they are for both. It asks whether the gem is unpacked, since a project can choose a ruby that Fledge never saw, and a gem that is only in its `.gem` file isn't a second copy. It looks in RubyGems' `cache` alone: nothing leaves `notices`, whatever its name. Outfit's rubies for Windows have `win32ole`'s `.gem` there. Part of that gem is offered under the Artistic License or the GPL, and a default ruby has it under the Artistic License, for which [Outfit's rulings](https://github.com/outfit-rb/build-tools/blob/trunk/docs/contributors/licensing.md#artistic-10-perl) have each ruby hold the source in `notices/sources/`.

Both come before a Mac app is signed, so a build doesn't sign code in files that the app won't have.

The released `fledge` is an app without `build-tools`, so it has none either. Its `GemFetcher` looks in its `cache`, but a file there is of use only when a project locks that version and the runtime of the project's app lacks it. Fledge's own gems are such gems, so a project that locks one at Fledge's version, such as `rubyzip` 3.7.1, needs one download before a build with no network and an empty cache. `fledge bundle` doesn't look there: its `GEM_PATH` is the person's cache. With and without the files, Fledge's app 0.37.9 locked, installed, and built the same for gems that Ruby carries, default gems, and gems that depend on either, online and offline (arm64 macOS, January 1, 2027).

Options that lost:

- **Runtimes without the files,** or a ruby of Outfit's without them. An app with `build-tools` would have to get them elsewhere, the audit would no longer match Outfit's bill of materials, and a ruby that a project chooses would still have them.
- **One sweep of the finished app,** before it is signed, which would be one rule in one place. A build would read and write every file to delete it, and take it out of the record of the app's entries again.
- **On iOS, the project's build phase leaves them behind,** and the project has Outfit's XCFramework as released. The rule would be in two languages, and run in each build of Xcode's.
- **The files left out as an app is packed.** The folder would differ from its archive, and a bundle's signature would seal files that aren't there.
- **The app's bills of materials without the files.** Nobody could then compare them with the released ones, and they already list other files that stay behind ([License audit](license-audit.md#what-the-bills-of-materials-describe)).

### What git ignores in a path gem

A git gem's folder is a checkout Fledge makes, which holds only what git tracks. A path gem's is one somebody works in, as the project's is, so it holds the same `.env`, notes, and logs, and the app would hand them out.

- **Outside the project,** `IgnoredFiles` is asked in the gem's folder, and what git ignores there stays out, unless the gemspec says the gem has it (`GemFiles.named`: the files it lists, and those under its require paths, but not "everything", as a gemspec that lists nothing or requires from `.` would have it) or a compiled file loads it. `fledge.kdl` can't speak for a folder outside its project, and the gemspec is where the gem's developer already does. This gives up the rule that a path gem ships each file its Ruby could read under `bundle exec`: a gem that reads an ignored file its gemspec doesn't list loses it, and the build's note names the file. Shipping those folders whole, with a sentence about it in the documents, was the other choice, and it ships `../my-gem/.env` without a word.
- **Inside the project,** the gem is part of the project, so [the project's rules](interface.md#what-ships-of-a-project) say what of it ships, and `PathPackage` judges none of its files that git ignores, such as one the developer compiled for their Ruby. Its gemspec gives no way round those rules, since one that lists its files with a pattern, as the project's own often does, would bring a `.env` back. What Fledge knows the gem needs ships all the same: the files its build left, and the libraries its compiled files load (`AppGems#needs`), often under an ignored `tmp/`.

`GemFolder` walks the folder once, the first time it is asked, and reads a file's bytes the first time they are wanted, then keeps them: the linkage check, the libraries beside a gem's files, and the entries that ship all read the same bytes. A walk never enters `.git`, which can hold more than the rest of the folder, nor the other `NEVER_SHIPPED` folders at its top, so every question above and the copy a build compiles in see the folder without them. For a path gem inside the project, `AppGems` also gives the walk what `ProjectFiles#never_ships?` says, so it leaves out the folder builds go to and any folder a `CACHEDIR.TAG` marks, which the project's copy leaves out too: no file there is read, cleaned, or judged, and none is copied for a build. `ProjectFiles` takes the folder builds go to when `CLI::Build` makes it, so that `AppGems` can ask it before `Assembly` walks the project.

On a phone, `AppGems` marks each extension's folder as built, so RubyGems loads the gem without a compiled file there, and leaves the compiling to [Phone projects](phone-projects.md).

## Compiling with the runtime's Ruby

`NativeBuild` unpacks the runtime into the work folder, writes a plan of jobs as JSON, and runs a script on the runtime's `ruby` that installs each gem with `Gem::Installer`, or builds a git or path gem's extensions with `Gem::Ext::Builder`, and writes back where each landed. The gems compile as `gem install` compiles them, with the runtime's `rbconfig`, headers, and libraries, so their compiled files link what the app has. Dependencies compile first, in order, so an extension that builds against another gem finds it. No Bundler is set up there, so RubyGems alone finds them: a git or path gem that another gem needs is also copied into the build's gem folder, as if it had been installed. `Bundle#gems_for` leaves out a gem in the project that has nothing to build, so `AppGems` adds it for the build when an extension needs it.

The script's environment is the developer's minus `RUBY*`, `GEM_*`, `BUNDLE_*`, and `BUNDLER_*`, with `GEM_HOME` the work folder, the runtime's `pkgconfig` and headers first on the search paths and the developer's Ruby's taken off them, and `MACOSX_DEPLOYMENT_TARGET` set to [the oldest macOS the app runs on](#the-oldest-macos-an-app-runs-on). On Windows, the script puts the toolchain of the MSYS2 that `Msys2Toolchain` found on `PATH`, as `gem install` does, and on x64 Windows and musl Linux [GCC's runtime where a link finds it](#gccs-runtime-on-x64-windows-and-musl-linux).

A git or path gem compiles in a copy of its folder (`GemFolder#copy_to`), since a build may need files the gemspec doesn't list, such as a submodule's sources. The copy leaves out `.git` and build output: CMake refuses to configure a build tree copied from elsewhere, and `gem install` builds with none there. The copy keeps each file's modification time, so that after the build, `BuiltFiles` tells what the build wrote by size and time, and reads only that; for a server gem it compares bytes, since `Gem::Installer` writes every file it unpacks. `BuiltFiles` keeps what the build left that the package didn't hold, so a gem whose build writes files outside its extension folder ships them where its Ruby looks, less [what a build writes for itself](#what-a-build-writes-for-itself); of a build tree the build left, it keeps only what Ruby may load. A path gem inside the project keeps what its build tree holds too, whatever git ignores there.

### What a Windows computer lacks

`Msys2Toolchain` looks for MSYS2 in Fledge's process, before a runtime is unpacked or llvm-mingw downloaded, and the script gets the folder that it found. Without MSYS2 no gem compiles, so none has failed, and the message lists them all. `Plan#compiled` answers which they are, since a gem that is [kept compiled](#gems-of-the-app-that-fledge-is-in) is compiled again when one that isn't needs it.

With MSYS2, the script writes the metadata of the gem that failed beside the tools that don't run, and Fledge's process asks that MSYS2's pacman which of the packages in it are missing. Packages are told of only once a gem has failed, since a gem can compile without one that its gemspec lists, as sqlite3 does with the SQLite that it compiles.

The metadata is the gem author's text, and it ends up in a command that somebody runs, so `Msys2Packages` passes over what can't be a package, with or without the versions that will do.

A build for another platform takes only `make` and a shell from MSYS2, so it never tells of a gem's packages.

Options that lost:

- **The script finds MSYS2, and tells Fledge that there is none.** Fledge would still have to word the list, and a build for another platform would download llvm-mingw first.
- **Each gem compiled without MSYS2, to see which fail.** One could compile with another compiler on `PATH`, and link that one's libraries.
- **A list in Fledge of the packages that gems need.** It would become wrong as gems change, and gemspecs have it.
- **The package worked out from what the gem's `extconf.rb` looked for.** A library's name isn't its package's: `pq` is in `postgresql`. pacman can look up a file only after it has downloaded its lists of files.
- **Every package that the gemspec lists, without asking pacman.** Somebody who has them would take them for the cause.
- **Installing the packages, as RubyInstaller does.** A build would change the developer's computer without asking.

### The oldest macOS an app runs on

That is the runtime's (`Platform::MACOS_MINIMUM`), or the newer one the project's `macos { minimum-version }` asks for. `App#on` raises the `Platform` the build is given (`Platform#needing_macos`), once, when the project is read, so every part that asks a platform for `macos_minimum` answers for the app: the compile, the check of compiled files, the libraries the app ships, the bundle, the wheel's tag, and `fledge.cfg`. The options that lost:

- **The version as an argument of each of those parts.** Each would take it beside the platform, and a part that was missed would hold the app to the runtime's macOS with no sign of it.
- **Each part reading `Config`.** `NativeBuild` and `Floors` know nothing of a project, and the phones' builds share them.

A `Platform` equals any other of its name, whatever macOS an app needs, since the build compares platforms to learn whether it is for this computer.

`NativeBuild.compiled` judges what a build compiled, a kept gem's files among them, and `AppGems` the files a gem came with and the libraries `Linkage` took from its folder, so that each problem can say what the developer can do about a file of that kind. It judges the files in the system's format for its processor, as `Linkage` does, since no other loads there. The project's compiled files outside a gem aren't judged, since a program may open one only where it can load.

`Platform#macos_required` is the newer version alone, `nil` otherwise, so that what a build writes for an app that says nothing, `fledge.cfg` and a kept gem's origin, is what it wrote before.

### What a build writes for itself

Under `bundle exec`, a gem's folder holds whatever its build left there, and its Ruby may read any of it, so a build's files ship: data an `extconf.rb` generates, outside the require paths or in its extension folder. Some files a build writes only for itself. `BuiltFiles::OWN_USE` names them: mkmf's `Makefile` and `mkmf.log`, RubyGems' `gem_make.out`, an autotools build's `config.log` and `config.status`, objects (`.o`) and static archives (`.a`), which only a link reads, and the `.dSYM` folder of debug symbols that `dsymutil` writes beside a library, which only a debugger reads. The `Makefile`, the logs, and `config.status` hold folders of the computer that ran the build. Fledge's build folder gets a new name each time, so two builds of one project differed, and the app showed its builder's paths. RubyGems removes the logs of a build that succeeds and leaves the `Makefile` (RubyGems 4.1.1, seen with bigdecimal 3.1.9 on macOS); a phone's build runs `make` with no `clean`, so all of them stay.

The rule covers only what Fledge's build wrote, so a file of one of these names that the gem's package holds ships as it is. It is one rule for a desktop and a phone, in the gem's folder and in its extensions folder. An app gets no `build_info/NAME.info` either: RubyGems writes there the options a gem was built with, often folders of the developer's computer, and only `gem pristine` and `Gem::Specification#build_args` read it.

Options that lost:

- **An allow list:** ship only the require paths and the shared libraries. It drops data an `extconf.rb` generates elsewhere, which the gem's Ruby reads under `bundle exec`.
- **The deny list, and in each extension folder only what Ruby may load.** It also catches generated headers and more of an autotools tree, but drops a file generated in `ext/NAME` that Ruby reads by its path.

Fledge can't tell which file a gem's Ruby reads, and an app that has everything it needs matters more than a stray header, such as an `extconf.h`, which still ships.

### What Cargo builds to run

A crate's procedural macros are shared libraries that rustc loads, and its build scripts are programs. Cargo compiles both for the computer that compiles the gem, which it calls the host, runs them there, and leaves them beside the gem's library. `Linkage` takes such a library for one of the gem's: without `CargoHost`, Fledge would refuse a gem for musl over a macro that needs glibc, ship a macro in a format that the app's system can't load, and refuse a gem for a phone whose Rakefile runs Cargo. `CargoHost` finds what is the host's, and `BuiltFiles` and `RakeBuild` leave it out.

Two rules find it, because Cargo has a folder for the host only when it is told of a target:

- **For another platform, and for a phone,** Cargo builds for the target in `target/TRIPLE/release` and for the host in `target/release`. What is in the host's working folders, such as `deps` and `build`, stays out. What is beside those folders ships, unless it is a macro, since a Rakefile may copy the gem's library to where a desktop's Cargo leaves it.
- **For the computer's own platform,** Cargo builds both in `target/release`. A macro is told by the symbol that rustc looks up in it, and a build script by its name. The other crates that only a macro uses can't be told from the gem's. They are static libraries (`.rlib`), which an app gets only from a path gem inside the project, or from a gem whose require path has Cargo's folder in it.

`BuiltFiles.shipping` has the same rules, so a kept gem that has a macro or a build script in it loses them as Fledge reads its file, and they need no new `Record::FORMAT`.

The options that lost:

- **Cargo's target folder outside the gem** (`RB_SYS_CARGO_TARGET_DIR` or `CARGO_TARGET_DIR`). The first reaches only `rb_sys`'s Makefile. The second moves the gem's library too, which a gem's Ruby may open in `target`, or its Rakefile copy from there.
- **Cargo's working folders outside the gem** (`CARGO_BUILD_BUILD_DIR`). Cargo still leaves a macro that is a member of the gem's workspace in `target/release`, and a library that a build script makes for the gem's to load goes out of the gem with the rest (seen with Cargo 1.91.1).
- **Deleting `target/release` after the build.** For the computer's own platform, it has the gem's library.
- **A program in rustc's place** (`RUSTC_WRAPPER`) that notes what it compiles for the host. Nothing would tell it what a build script writes, a gem or a developer can set another wrapper, and on Windows it has to be compiled.
- **`Linkage` passing over a library that can't load on the platform.** The app would have the macro, and a gem whose own library can't load would no longer be refused.

### The folders of the computer that compiles

What a build leaves for the app also tells of the computer it ran on. Xcode's linker lists each object file it read by its path, for a debugger. A C file's `__FILE__` is the path the compiler was given, which CMake makes absolute. Rust puts the path of each source file that can panic into the library, under `~/.cargo`, so an app told everyone the name of its developer's account. For macOS and iOS, and for every platform another computer compiles for, `HiddenFolders` writes underscores over the home folder, the project's, the build's, and Cargo's, as many bytes as each had, so nothing in a file moves, and `MachoEdit` signs the file again.

It runs where a gem is compiled (`NativeBuild` and `MobileExtensions`), so every later step, and every file Fledge writes of a compiled gem, has the same bytes. In a desktop's Mach-O file it leaves the load commands that list libraries and run paths, by which `ShippedLibraries` searches this computer, and which `RunPaths` and `Linkage` then judge. On iOS, where nothing searches, the absolute run paths go in the same step.

Options that lost:

- **Compilers' flags** (`-ffile-prefix-map`, `--remap-path-prefix`, and the linker's `-oso_prefix`). Each covers one tool, the flags in a gem's `extconf.rb` can replace them, and `RUSTFLAGS` makes Cargo ignore the flags in a gem's `.cargo/config.toml`. A build for another platform gives Clang the first all the same, in its driver, where no gem replaces it: the linker sorts a file's texts by their hashes, so the build folder's name, which differs each time, would change their order.
- **`strip -S`.** It takes out the linker's list of object files, and neither `__FILE__` nor Rust's paths.
- **Refusing a file that holds such a path.** Nearly every gem with a Rust extension would be refused, and its author could do nothing about it.

### Compiling for another platform

On another computer, a gem is compiled for its platform by the script that compiles it at home, on the Ruby of this computer's runtime. RubyGems still unpacks, builds, and installs the gem, so `BuiltFiles`, `Floors`, and `Linkage` see what they see of any build, and a kind of extension that RubyGems learns to build needs nothing here. `CrossRuby` changes what the build finds:

- **RbConfig.** `RUBYOPT` has each Ruby of the build, those a gem's own scripts start among them, load `TargetRuby`, which loads the target runtime's `rbconfig.rb` in place of its own before RubyGems loads. So an `extconf.rb` asks its questions and gets the target's answers.
- **The platform constants** are the target's, for the whole process, as `CROSS_COMPILING` is this computer's (`TargetPlatform`, which a phone's build loads too). A gem that reads `RUBY_PLATFORM` otherwise compiles wrongly, some in silence: digest-blake3 1.8.9 for Android from an ARM Mac lacked 11 functions, and curses 1.7.0 didn't compile for Windows.
- **Headers and libraries** are the target runtime's. The variables by which a compiler or pkg-config would find this computer's are cleared, since a gem that links one of its libraries can't load on the target.
- **Compilers** come from a `CrossTools`, which answers a name for messages and an environment. Each target's system has a subclass, such as `WindowsTools`, which knows what starts each tool for it, and its `CrossBuild::Target` answers which gems can't be compiled.

`CrossTools` puts drivers on `PATH` under the names that the target's tools have, and each starts llvm-mingw's. The compiler's driver puts right what differs between Clang here and the compiler on the target; the comments of `compiler_driver.sh` say what each line is for. It is a script on macOS and Linux (`ToolScripts`), and on a Windows computer, which starts no script by a compiler's name, a program that llvm-mingw compiles as the build begins (`ToolPrograms`), so that no binary is in the repository. A driver does so for every tool that starts a compiler (mkmf, CMake, a `configure`, make), where a value in RbConfig reaches mkmf alone.

A Windows computer that compiles for Linux differs in two more ways. Each link of the runtime's is written as a copy of the file it leads to (`Archive.unpack_without_links`), since the linker reads `libruby.so`, a link, and an account there may not make links. And `TargetRuby` answers what Ruby on Windows tells by the end of a file's name, so that mkmf finds `make` and the program it has just linked.

An extension must not need a DLL that the app lacks. A link takes a DLL from the runtime's `bin` when it is there, as LLVM's C++ library is for ARM64, and otherwise a static library, because `LlvmMingw` leaves the link files of llvm-mingw's DLLs packed. `-static` lost: it reaches only a link whose command line holds it. MSYS2's libstdc++ in place of libc++ would let a gem catch what one compiled by GCC throws, but it takes 60 MB more, from a server that removes old versions.

What the script can't know, it is told, or it tells: a gem that was compiled without a library its `extconf.rb` looked for gets a warning, because at home a developer may have installed that library, and the gem would lose a feature in silence.

For Linux, `LinuxTools` gives llvm-mingw's clang and lld the files of a Linux, which `LinuxSystemFiles` downloads: Debian 10's packages, whose glibc is the oldest that an app runs on. What a link takes from them is what one on such a Linux takes, GCC's `libgcc` and its shared `libstdc++`, so an exception passes from one gem's extension to another's as it does there, and the compiled files need no newer system. `LinuxSystemFiles::Debian` has the rules for what is written of a package. The same files serve both of ARM64's runtimes, though the default one needs glibc 2.39: the linker passes over what its libruby asks of a newer glibc. libgcc is another matter, since a link puts it into the file: GCC 10 and later have code for ARM64 call functions of libgcc for atomic operations, as the runtime's OpenSSL does, and a gem linked with it and GCC 8's libgcc compiles and doesn't load. So ARM64's libgcc is Debian 11's, whose GCC is 10.

A gem's build may leave a program beside its extension, as sqlite3's leaves SQLite's shell, and each program holds the C library's start code. ARM64's is under the LGPL with no exception before glibc 2.37 ([The floor of a Linux runtime](runtimes.md#the-floor-of-a-linux-runtime)), so Fledge has a few lines of its own in its place (`linux_system_files/start.c`). Refusing a gem that leaves a program lost, since it would refuse sqlite3. The start files of a newer glibc would be one more package to pin, of another distribution, for the work of those lines. For musl, the files are of a GCC toolchain (bazel-contrib/musl-toolchain), whose release GitHub keeps from changing, and `LinuxSystemFiles::Musl` leaves out its programs and each shared library of GCC's. So every link takes the static ones, as [a build on musl](#gccs-runtime-on-x64-windows-and-musl-linux) does. It takes the debugging information out of those, which GCC compressed with zlib and llvm-mingw's linker for Windows, which has no zlib, can't read.

The options that lost for the system's files:

- **zig, or LLVM's C++ library.** Two extensions with different C++ libraries can end the process when an exception passes between them.
- **AlmaLinux's packages,** which are more than three times as large, and in a format that GNU tar doesn't read.
- **The manylinux images,** hundreds of megabytes each, which lack parts.
- **conda-forge's packages.** Whoever downloads them takes on the terms of the site that serves them.
- **Files that Fledge publishes.** It would become the distributor of files under the GPL and the LGPL.
- **Bootlin's toolchains, or cross-tools' musl-cross,** for musl. Neither promises that a release stays as it is.
- **Alpine's packages,** for musl. Alpine keeps only the newest build of each.
- **Every static library of a package, and a check of what a link took.** The check would refuse a gem for a file that needn't have been there. With the ones an app may not hold left out, a link that asks for one fails, or takes the shared library.

The options weighed for `RUBY_PLATFORM`, against a gem doing what it does when it is compiled on the target:

- **The constant replaced for the whole process,** chosen, as Ruby's cross build and rake-compiler do.
- **An answer by which file asks** (`const_missing`): `defined?(RUBY_PLATFORM)` becomes `nil`, and a gem that starts a script on Windows still fails.
- **This computer's value inside mini_portile2 alone:** pg and others choose the target's flags in classes that inherit from it.

With the constant replaced, a gem no longer puts `sh` before a script for a Windows computer, as mini_portile2 does by that constant, so sqlite3 2.12.0 for Linux would not compile on Windows. `ShellScripts` puts it there where Ruby starts a program, for a file whose first line gives a shell, since a script for another interpreter would fail under `sh`.

The shapes weighed, against a gem doing what it does when it is compiled at home:

- **RubyGems' build on this computer's Ruby, made to answer for the target,** chosen. One script compiles for every platform, and what a target adds is its tools.
- **`MobileExtensions` with desktops among its targets.** It builds each kind of extension itself, since a phone's files go elsewhere than RubyGems puts them. A desktop's go where RubyGems puts them, so Fledge would write again, and keep in step, what RubyGems does. It also can't build a gem that has CMake or `configure` without an `extconf.rb`.
- **RubyGems' `--target-rbconfig`** (RubyGems 4.1). mkmf reads the target's values, but a gem's `extconf.rb` reads this computer's RbConfig, builders for Rake, CMake, and `configure` ignore the option, and RubyGems leaves the extension out of the gem's `lib`, where it puts it at home.
- **A class of its own beside `NativeBuild`.** It would repeat the order of the gems, the plan, and the judging.
- **The target's Ruby in an emulator.** Wine or QEMU would be another program for a developer to install, and slower.

A Rust extension compiles for the target that Rust has for the platform (on Windows, a `gnullvm` one, whose standard library links against LLVM's tools as they come), with the Rust the developer has, since a gem's `Cargo.toml` can ask for a version of its own. It takes a second install, by `rustup`, so a gem is refused with the command when Rust lacks the target. For musl, Rust makes a shared library only when it is told not to link musl statically, and a wrapper of `rustc` tells it, since a gem's Makefile that exports `RUSTFLAGS` hides Cargo's flags for a target. Refusing every Rust extension lost: rb-sys builds for another platform with no change but the variables `CrossTools` sets.

### GCC's runtime on x64 Windows and musl Linux

MSYS2's `g++` links an extension against `libstdc++-6.dll`, which no computer without MSYS2 has and no runtime contains: a DLL shipped on its own isn't covered by the GCC Runtime Library Exception, so it is under the GPL (outfit-rb/build-tools#11). Linked into the extension, the runtime is covered. So before the gems compile, `NativeBuild::GccRuntime` copies `libstdc++.a`, `libwinpthread.a`, and `libpthread.a` from the developer's MSYS2 into the `lib` folder of the build's copy of the runtime. mkmf has the linker search that folder before the compiler's, and the linker takes a static library from the first folder that has the name, so the extension imports only Ruby's DLL and Windows'. Each extension grows by about 2.6 MB (GCC 16.2.0). The libraries come from the developer's MSYS2 because a static libstdc++ has to match the headers the gem compiles with. No app gets them: `Assembly` unpacks the runtime again from its archive.

A build that doesn't search that folder, as one by CMake or cargo may not, still links the DLL, and `Linkage` refuses the gem. ARM64 Windows needs none of this: its compiler is Clang, and its runtimes contain LLVM's `libc++.dll` and `libunwind.dll`.

musl Linux takes the same path for another reason. Alpine installs `libstdc++.so.6` only with a package of its own, so auditwheel's musllinux policy, which `Linkage` follows there, lets no file assume it, and `Linkage` refuses an extension that needs it. On musl, `GccRuntime` copies the `libstdc++.a` that the developer's `g++` names with `-print-file-name` into the same folder; Alpine's `libstdc++-dev`, which `g++` depends on, holds it. A compiler with no static libstdc++ leaves the folder as it was, and the extension, if it needs the shared library, is refused as before.

A Rust extension on musl needs another of GCC's libraries, `libgcc_s.so.1`, which unwinds the stack for a panic and which Alpine also installs with a package of its own. rustc passes `-lgcc_s` whenever it links a shared library, and GCC's `-static-libgcc`, which `RbConfig` has and rb_sys hands on to the link, changes only the libgcc that GCC adds itself. So `GccRuntime` writes a `libgcc_s.a` into the same folder: a linker script that lists the static `libgcc_eh.a` and `libgcc.a`, which the linker then takes from the folder of the compiler that links. ferro-kdl 0.6.0 grows by 206 KB, to 3.7 MB (GCC 15.2.0). rb_sys and RubyGems' cargo builder have the linker search the folder, and a gem that runs cargo itself doesn't, so on musl the build also puts the folder first in `LIBRARY_PATH`. GCC then has every link search it, one by CMake included, so those links take the static libstdc++ too, and the runtime's static OpenSSL and libyaml, whose headers `CPATH` has the compiler read already.

Options that lost:

- **Flags in the gem's build options** (`--with-ldflags=-Wl,-Bstatic -lstdc++ ...`). They take the place of the developer's own, and work only after the extension's objects on the command line: before them, the extension still imported `libstdc++-6.dll`.
- **`-static-libstdc++` in `RbConfig`.** An `extconf.rb` would see another `RbConfig` than the app's, and the extension still imported `libwinpthread-1.dll`.
- **`LIBRARY_PATH`, on Windows.** GCC 16.2.0 searches its own folders first, so the extension still imported both DLLs.
- **Static libraries in the runtime.** They would be another GCC's than the developer's.

Options that lost for Rust on musl, each tried with Alpine 3.24's Rust 1.96.1 and GCC 15.2.0:

- **`-static-libgcc` in `RUSTFLAGS`.** The extension still needed `libgcc_s.so.1`.
- **`-C target-feature=+crt-static`.** rustc refuses to build a shared library for the target with it.
- **`RUSTFLAGS` with `-L` and the folder.** It links the static library, but cargo then ignores the `rustflags` in the gem's `.cargo/config.toml`, so the gem would compile without flags its developer chose.
- **A linker of Fledge's, which passes `-lgcc_eh` for `-lgcc_s` and starts the compiler.** It links the static library, but it is a program to maintain, and a gem that names its linker, as rb_sys does with `-C linker=gcc`, passes it by unless it also stands in for `gcc` on `PATH`.
- **A copy of `libgcc_eh.a` named `libgcc_s.a`.** It lacks the functions of `libgcc.a`, so a gem that links C code using one of them, such as `__mulxc3`, would not link.

## Compiled gems kept in a project

Only a Mac compiles for macOS and iOS, so `fledge vendor` and `fledge ios vendor` keep what one compiled, and a build on any system uses it. A kept gem comes back as the value its compile made: a `CompiledGem` for a Mac app, a `GemBuild` for each slice for iOS. So nothing after the compile knows which it has, and every check runs on both: the floors and the skipped extensions (`NativeBuild.compiled`), the linkage, the run paths, and what never ships (`BuiltFiles.shipping`, `LeftFiles.shipping`).

An `Origin` holds all that could change the compiled files, and a build uses a file only when its origin equals the one the gem has now. Three parts of it aren't obvious:

- **The Ruby is Outfit's archive,** by the SHA-256 in the runtime's kit, beside its version, since Outfit can build one version again with other headers and libraries.
- **A path gem's source is a digest that is the same on every system.** A Windows checkout can have CR LF in its text and a file where a link was, and a developer's folder holds files git ignores, which a checkout elsewhere lacks. So the digest leaves all three out (`GemFolder#digest`). So a build that reads a file git ignores isn't compiled again when that file changes. Counting such files would leave a kept gem of no use on any other computer.
- **Build options are kept as a digest,** since they often hold a folder of the developer's.
- **The deployment target is in it only when the app needs a newer macOS than the runtime's,** so a file compiled for an app that doesn't say has the origin it had before. A file compiled for an older macOS than the app's would load, and is still compiled again, since a gem's build can leave out what the older macOS lacks.

The gems a gem depends on are in its origin too, because an `extconf.rb` may use their files, as one that builds with Rice does. Which of them it did use, nothing records, so a new version of any means a compile.

A phone's app has one copy of a library that several gems link from outside them (`ForeignLibrary`). Two files compiled at different times can hold two copies, so `Phone` refuses both files, and `PhoneExtensions`, which can compile, compiles such gems again together.

A project that ships macOS libraries of the developer's computer doesn't use kept gems for its Mac app: `ShippedLibraries` finds them by the run paths a compile left, and a kept file has lost those. Such an app is built only on a Mac anyway.

A change to what a build leaves for the app, or to what a file holds, raises `Record::FORMAT`, or a Fledge would use a file that another one compiled by other rules.

### The form of a file

A file is a gzipped tar of a manifest in JSON, which holds the origin, each path, its mode, and its links, and of each file's bytes, named by their SHA-256. The options weighed, against "never misreads one", "a commit shows only what changed", and a file that is copied or named in a message:

- **One archive for each gem and platform,** chosen. Git stores it as binary, so no line ending in it changes. A damaged byte fails gzip's checksum or a SHA-256. It is written with `RepeatableTarGz`, as npm's packages are, and read with RubyGems' tar reader, so the manifest is the one format that is Fledge's to maintain.
- **A `.gem` for the platform,** which RubyGems could install. RubyGems has one name for a device and the Simulator, a git or path gem has no `.gem`, an installed one has other files than a compiled one, and `Gemfile.lock` would have to lock it.
- **A folder of the files for each gem.** Git for Windows would change the line endings of a text file a build left, a zip would lose modes and links, and a message couldn't name one file to compile again.
- **One archive for the whole app.** Every change to one gem would write all of them again.
- **JSON alone, with the bytes in base64.** A third larger, in one line.

A file is input from whoever can change the project, and a review shows it only as binary. `Layout` therefore reads a record against the whole of what a build leaves for the platform, not against a list of known tricks, before anything of it is written: which lists it has, which kinds of entry and modes are in each, a file for each library of each slice, and no entry at or under another that isn't a folder. A record that differs is damaged, as one with a byte changed is. `Entry#write_into` refuses a link at its path or on the way there besides, since it serves every writer, and since a disk may take two names in a record for one.

The file's name has the gem's version, as `vendor/cache`'s have, so a project on two branches with two versions has a file for each. The other choice, one name for every version, would replace a file on an update and leave nothing to delete.

### Where the reading and writing belong

- **Classes that take a compiler's place,** chosen: `NativeBuild`, `CrossBuild::Compiler`, and `MobileExtensions` already stand between the gems and the app, and `VendoredGems` alone knows of files.
- **`AppGems`,** which has the packages. It would then have two ways to come by a compiled gem, and a third for phones.
- **`GemFetcher`, as one more place a gem comes from.** A kept file isn't a gem: it holds what the compile added, and needs the gem's package beside it.
- **`Assembly` and `MobileProject`, which would add the files as they lay the app out.** The checks run before that, so nothing would judge them.

## Gems of the app that Fledge is in

An app with `build-tools` can make others by an ordinary build, for people with no compiler. Its gems were compiled for the runtime that such a build uses, so `AppAround` gives them to it. They come by the seam that a project's kept gems do, with the same `Origin` to match by, and no step after the compile can tell where a gem is from. `AppAround::Compiler` stands behind `VendoredGems::Compiler`, so the order is the project's file, then the app's files, then a compiler.

`fledge build` writes a `Manifest` of each gem that it compiled into the app's `tools/fledge/gems`. It has the gem's `Origin` and the paths of the files. It has no digest of them, because a build signs the files after it writes the manifest. So a manifest is trusted as far as the app is: whoever can change one can change the files. What it must not do is lead a build out of the app, to a person's files, which `Manifest#record` checks through links too.

A signed Mac app's `.gem` of a precompiled gem isn't the published file, and no two builds of the app have the same one ([Signing](signing.md#the-gem-files-of-an-app)). So a project locks the SHA-256 that the app's own `Gemfile.lock` has, and `AppAround#gem_file` answers with the app's file for it. `GemPackage` takes the SHA-256 that is locked as the gem's origin, so a gem that was compiled beside such a gem still matches its `Manifest`. The file is trusted as the compiled files are.

Traps:

- **An app has a part of a git repository:** the folders of the gems it ships, with what their builds left there. A gem compiles in its repository, since its build may need any file there, so `AppAround::Compiler` fetches the repository of a gem that has to compile, and of each gem with an extension that its build needs. A build has one copy of a repository, so every gem of it takes the fetched one.
- **What differs has to be said before the compiler starts.** Without a compiler, the build ends there, and that line is the only one that says why the app's gem didn't do.
- **A Mac app's compiled files name its libraries by a path to `lib/shipped`,** where they once named the developer's. So `ShippedLibraries` looks for each library in the app by its file name, and a kept gem's lost run paths, for which `store_for` passes over `vendor/fledge` in such a project, don't matter here.
- **A git gem's files on Windows have lost their modes and links,** so a build there for macOS or Linux takes them from git.

Options that lost:

- **The SHA-256 of the signed file in a project's `Gemfile.lock`.** Bundler stops when RubyGems.org has the gem, and the next version of the app has another file.
- **The published `.gem` beside the signed one,** in any form that gives its bytes back. Apple would refuse it, or it would be hidden from Apple.
- **A list in the app of each signed file's published SHA-256.** The app's `Gemfile.lock` is that list.
- **A second copy of the compiled files, in an archive,** as `vendor/fledge` has them. Nothing would sign the code in it, and Apple's page [Customizing the notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) says that the notary service processes nested containers.
- **Matching by the app's folder alone.** It doesn't show the archive of Ruby, the build options, or the gems that a gem was compiled with.
- **A flag or a variable that says which app.** The Fledge in an app is always in the same place there, which the launcher checks before it starts.
- **Compiling from the app's copy of a git gem.** A build that needs a file from elsewhere in the repository would fail, or leave a part out without a word.

## Executables

A gem's commands are files in Ruby's bin folder, one that RubyGems writes for each command and, on Windows, a `.bat` file beside it. `GemExecutables` writes them for every platform, so no part of this needs the app's Ruby to run on the computer that builds the app, and an app's executables are the same bytes wherever it is built. `GemWrapper` holds the two texts, ported from RubyGems.

The port follows what a runtime's RubyGems would write: the sh lines that find the `ruby` beside the file, since every runtime is relocatable, `/usr/bin/env ruby`, since no path of the build computer may be in the app, and the `.bat` for a `ruby.exe` in the same folder. A change in RubyGems' wrapper reaches an app only through this port; `test/gem_wrapper_test.rb` fails when the RubyGems of the pinned Ruby writes another text.

A gem's scripts are read from its files as RubyGems unpacks them, before anything compiles it, which is what `gem build` would have packed. A command whose script the gem doesn't have gets no file, and of two gems with one command the one installed later has it, both as `gem install` does.

Writing them by running the runtime's RubyGems lost: it needs a Ruby of the app's platform to run on the build computer.

## The run paths of compiled files

A compiled file lists in its run paths (RUNPATH and RPATH in ELF, `LC_RPATH` in Mach-O) the folders where the loader looks first for the libraries it needs. Three kinds of file reach the app with a folder of another computer there:

- Extensions that the build compiled. mkmf links every extension with `-Wl,-rpath,$(libdir)` when the Ruby's `RbConfig` sets `RPATHFLAG`, as the Linux runtimes' Rubies do, and `libdir` is the folder the build unpacked the runtime into. A Rakefile or cargo can add any other, on any platform.
- Precompiled gems' files, as their builders linked them: google-protobuf 4.30.2 lists a RUNPATH under `/usr/local/rake-compiler/ruby/`, and nokogiri 1.17.2 also lists folders under its author's home folder. A precompiled gem gets into an app only when its build admits the runtime's Ruby, so the current builds, which exclude Ruby 4.1, arrive as source builds on a 4.1 runtime.
- Libraries a macOS app ships, which come from the developer's computer and can have an absolute `LC_RPATH`, as conda-forge's and Homebrew's do.

`RunPaths` is the one rule for all of them: it keeps each run path relative to the file (`$ORIGIN` and `${ORIGIN}` in ELF, `@loader_path` in Mach-O), in order, and drops every other. Absolute ones go, and so do ones relative to the working directory, which depends on where the app runs, and `@executable_path`, which leads from the program that started the process: the launcher in the app, `ruby` under `bundle exec`. A file with nothing to drop ships byte for byte as its gem has it. `RunPaths` is told the app's system and edits only files in the format that system loads (`Binary::LOADED_BY`, the table `Linkage` judges by too). A gem's file for another system never loads there, so it ships as it came and nothing edits it. The `.gem` file in the `cache` folder of an app with `build-tools` keeps the run paths that its author linked: a file under the gem's name and version has to be its author's, though neither `gem pristine`, which checks the file against the checksums in it, nor the app's Bundler, which loads the installed gem, compares it with the SHA-256 in `Gemfile.lock`. A build that signs a Mac app [signs the code in it](signing.md#the-gem-files-of-an-app), and changes nothing else.

`AppGems` applies it where it assembles a desktop app, to every file of the gems that ships, however the file reaches the app, in one `RunPaths` instance whose cache keeps what it has edited. A gem from a server, from git, or from a folder outside the project ships as entries. A path gem inside the project ships as part of the project's copy, so the files that change it are of two kinds. What its build wrote and the libraries its compiled files load (`AppGems#needs`, which git may ignore) are `AppGems#app_files`, which `Assembly` adds to the project's copy or puts in place of the project's own. The compiled files of its folder that the project's copy holds are `AppGems#replacements`, which `Assembly` puts in place of a file `ProjectFiles` ships and never adds to the app, since `ProjectFiles` alone says what ships (it leaves out the folder builds go to, and a folder a `CACHEDIR.TAG` marks). The project's compiled files outside a gem's folder ship as the developer has them. The check of compiled files takes its bytes from `AppGems#shipped`, which asks that same instance, so it judges the bytes that ship: a file that appears in the gem's folder and its extensions folder, in the check, and in the entries, is edited once. `NativeBuild` leaves what it compiled as it is, because the macOS search below must still see the run paths each file came with. A phone's gems don't pass through it.

`Bundle::Sources` leaves a path gem inside the project that has no extension and no executable out of `Bundle#gems_for`, since Fledge has nothing to build or write for it. Such a gem can still hold a compiled file, one its developer compiled into `lib`, say, which ships with the project's copy. So `AppGems` asks `Bundle#project_gems` for every gem of a folder of the project and takes through the steps above each whose folder holds a compiled file the app ships: a file in the format the app's system loads (`Binary::LOADED_BY`) that `ProjectFiles` doesn't leave out. Its libraries are judged and its compiled files cleaned as any gem's are. It installs nothing, since its files ship with the project's copy, and it has no executable to write a wrapper for. A gem that holds none is only a part of the project, and nothing of it is read beyond the first eight bytes of each file.

On macOS, `ShippedLibraries` first searches this computer for each listed library with the run paths the gems' files came with, because dyld on the developer's computer finds a Homebrew or conda library through them. Every step after the search uses the files as they ship: the linkage check, `ShippedLibraries#unreached`, and the entries written into the app, the copies of the shipped libraries among them. `NativeBuild::Floors` reads what the build wrote, before the cleaning, which doesn't matter because the oldest macOS, the glibc, and the libstdc++ a file needs don't depend on its run paths. A gem whose library only a deleted run path reached is refused by the linkage check, and the message says which run paths went.

An ELF file is edited with the `patchelf` gem, and a Mach-O file with the `ruby-macho` gem (`MachoEdit`, which `ShippedLibraries` uses for its edits too), then signed ad hoc with ruby-macho's `codesign!`, since Apple Silicon runs only signed code and an edit breaks a signature. Every computer edits and signs by the same code, so one file gives the same bytes wherever the app is built. Assembly signs every Mach-O file again with the developer's identity ([signing](signing.md#where-signing-comes-in-the-build)). A Mach-O file that Fledge can't read or edit stops the build naming the file, as an ELF file does. A universal file is edited and signed a part at a time, since its parts may list different run paths.

Two things `MachoEdit` does before it asks ruby-macho to sign. It takes the old signature out, keeping only its identifier and whether the linker made it, so that nothing else of the signature is kept, as `codesign --force` keeps nothing, and so that ruby-macho never walks an index of blobs that a file made up. A signature the linker made stays marked as one, because Xcode's `install_name_tool`, which the build phase of an iOS project runs, signs again only such a file, and a build for the Simulator signs nothing after it. And it passes an identifier, the old signature's or else the file's name, since ruby-macho would otherwise work one out from the file.

Options that lost for the edits:

- **Xcode's `install_name_tool`, `lipo`, and `codesign`.** Only a Mac has them.
- **`codesign` on a Mac, and ruby-macho's signer elsewhere.** A file edited on Linux and one edited on a Mac would differ.
- **`llvm-install-name-tool`.** About 80 MB for each developer to install.
- **rcodesign for edited files.** It would be a program for each developer to download, where ruby-macho, which edits a file, signs it too.

`patchelf` is Homebrew's pure-Ruby gem (MIT, on `elftools`, MIT, which needs `bindata`, BSD-2-Clause, and `logger`), a runtime dependency of the fledge gem with no native extension. Its default saver, to write a value that isn't already in the string table, needs a new LOAD segment that it doesn't implement (`PatchELF::MM#new_load_method` raises `NotImplementedError`), and it did so on every small file LLVM's linker made. `RunPaths` uses its `patchelf_compatible` saver, which writes a shorter value over the old one in place as NixOS's `patchelf` does. The value is shorter than the old one except `$ORIGIN` for a RUNPATH shorter than seven characters, which that saver grows by resizing `.dynstr`. A file it can't read stops the build, naming the file, since shipping it unchanged would ship the path. `RunPaths` requires `patchelf` only when it rewrites an ELF file, because `.github/scripts/fetch_pin.rb` loads `lib/` through `tasks/runtime_builder.rb` in CI's runtime build, which runs without the bundle and so without the gem.

Options that lost:

- **Writing ELF editing for Fledge.** CONTRIBUTING's "Reuse before you build": a maintained gem does it, and every byte Fledge wrote would be code to maintain.
- **Clearing `RPATHFLAG` before mkmf loads.** It covers only mkmf's builds, not a Rakefile's or cargo's, and relies on `RUBYOPT` reaching every child process of the build.
- **Editing the runtime's `rbconfig.rb`.** It is a file of Outfit's. Changing it breaks the license audit's match with Outfit's SBOM and the parity check's `RbConfig`.
- **`patchelf`'s default saver.** It raised `NotImplementedError` on small files, as above.
- **Setting an empty RUNPATH** for a file with no relative folder. The gem lets a value be empty, but what loaders do with an empty RUNPATH wasn't checked, so `$ORIGIN` is the value that is certainly the file's own.
- **Running the tools in `NativeBuild`, as #425 did for ELF.** The macOS search for shipped libraries needs the run paths a file came with, and a precompiled gem never passes through `NativeBuild`. Two places for one rule would also give two sets of tests and two meanings of "relative".
- **Deleting only absolute run paths, and leaving `@executable_path`.** `@executable_path` leads from the program that loads the file. In the app that is the launcher or the runtime's `ruby`, so what it reaches depends on who loads the file, and `bundle exec` on the developer's computer reaches something else again.
- **Giving a Mach-O file left with none an `@loader_path` entry, as an ELF file gets `$ORIGIN`.** ELF needed it because `patchelf` can't remove the tag. ruby-macho deletes a Mach-O file's `LC_RPATH` commands, and a file without one is what mkmf builds there.
- **Keeping each part's run paths apart in `Binary`.** `Binary` would then hold the needs of every part for `Linkage`, which would then judge the part for another processor, which the app never loads.
- **Cleaning every compiled file under `app/` in `Assembly`.** It is the one place every file passes, but it can't tell a gem's file from the project's own, which ship as the developer has them, and it would clean a project's compiled file that no gem owns.
- **Deciding in `Bundle::Sources` that a gem inside the project holds a compiled file.** It would have to know which files of the project ship, which is `ProjectFiles`' to say; a second rule in `Sources`, which reads only the lockfile and the gemspecs, would differ from it.
- **Taking every gem in a folder of the project through the steps.** Fledge would evaluate the gemspec of every such gem and judge it for its Ruby version, so Fledge could refuse the app over a gem that only ships with the project, whose files no step would change.
- **Cleaning the files in the gem's folder on the developer's computer.** The developer's folder is theirs, and the app can ship edited bytes without touching it.
- **A separate rule for the shipped libraries' copies.** They come from the developer's computer, so they can list a Homebrew prefix as a gem's files list a builder's Ruby. `ShippedLibraries` hands the copies to the same `RunPaths` before it rewrites their needs.

## Judging compiled files

Every compiled file the app's gems carry passes `Linkage` for the platform, judged as it ships, with [the run paths of other computers taken out](#the-run-paths-of-compiled-files). A file for another processor or another system is never judged, and provides nothing, since it is never loaded. In a Mac app that goes for a gem's files for iOS too, though both systems have dyld and its format. A file for another Ruby isn't judged either, and provides nothing ([Another Ruby's DLLs](#another-rubys-dlls)). A needed library passes when the system provides it (a fixed list for each OS, and every DLL in `linkage/windows.yml`), the runtime ships it, the gem itself carries it, [a gem it depends on does](#libraries-that-a-dependency-carries), or `fledge.kdl` lists it (`system-libraries`, `carried-libraries`, `host-libraries`, `visual-c-runtime`). A git or path gem's compiled file may load a library from elsewhere in its folder (Lota's loads the libraries a task of its repository built under `tmp/`): `Linkage` takes the one the loader would, on macOS where dyld's run paths lead, on Linux the first in a folder the file's RUNPATH (or RPATH) lists, or else any of that name, which the gem's Ruby may load by its path first. The app carries the libraries taken, and leaves out the other files of their names. Everything else is a refusal, grouped one per file, with the `fledge.kdl` line that would allow it where one could. A need of GCC's C++ runtime on x64 Windows is refused with what its gem's developer can do instead: compile a gem that arrived compiled from its source, or change how the gem's build links. On macOS, `Linkage::Dyld` follows `@rpath` and `@loader_path` through the run paths of each file and of the files that load it, as dyld does, so a library the gem carries but no run path reaches is refused too.

### Libraries that a dependency carries

Every desktop's loader gives a need the library already loaded under its name, before it looks at any file. A gem that requires its dependencies before its extension relies on that, as Ferro's gems do, so a need passes when a dependency carries a library of that name. `Linkage` goes by one name for each loader: for glibc's and dyld, the one that the library gives itself, and for musl's, its file's. Whether the gem's Ruby does require them first, `Linkage` doesn't read, as it doesn't for a library of the gem's that has another file name. Only dependencies count, since nothing says that the Ruby of any other gem runs first.

Two of the loaders know a loaded library by more names, which `Linkage` leaves out. glibc's also finds it by the name that an earlier search used, so a library with no SONAME can answer to its file's name (`_dl_name_match_p` in glibc 2.39's `elf/dl-misc.c`). Whether a search or a path loaded it depends on the gem's Ruby. dyld finds it by its install name whenever that equals the need, an absolute path included, but for a need that begins with `@loader_path/` or `@executable_path/`, which dyld expands first (`Loader::getLoader` in dyld-1378's `Loader.cpp`, and seen on macOS 27.2.1). An absolute path is a place on the computer that built the library, and a gem made to be shared has an `@rpath/` name.

All of this is about the app's process. A program that a gem carries runs in one of its own, which begins with nothing loaded, so `Linkage` gives it a `NothingLoaded` in place of the `LoadedLibraries`, and refuses a library that only a dependency carries. The program may still find it: on Windows, it inherits the app's `PATH` and [searches it](launcher.md#the-folders-windows-searches-for-dlls), and a gem's Ruby can add a folder there. `Linkage` can't see whether one does, and if none does, the program can't start on any computer, so the refusal stands.

Windows' loader also matches a loaded DLL, by its file name, so a need passes there when a dependency carries a DLL of that name. But requiring the dependency may not be enough: [Windows looks in no gem's folder for an app](launcher.md#the-folders-windows-searches-for-dlls), so something has to load each DLL by its path. Some gems' Ruby does, as Ferro's does from ferro-std 0.1.2 on, and some only adds a folder to `PATH`. `Linkage` can't tell which. The app has every file it needs and its developer can make it run, so the build warns in place of refusing. The warning says how to find out, because for a gem that loads its DLLs there is nothing to do.

musl's loader knows a library by its file's name only when its search found the file, and not when Ruby opened it by its path. So a dependency's library passes that its Ruby only opens by path, and the app stops. `Linkage` doesn't warn of it, since a gem with an extension that needs the library, as Ferro's have, loads it the other way, and a warning would be wrong for every such gem.

`Linkage::LoadedLibraries` has all of this that differs from system to system: the name by which the loader knows a library once it's loaded, and whether a gem's Ruby has to load it by its path. `Linkage` asks one such object, of the gem's dependencies, and says what the answer means for the build.

So a need has three results: met, refused, or met on a condition that Fledge can't check. A refusal is one gem's, and `Linkage#problems` returns it, since `AppGems` tells which gems it refused. A condition is the whole app's, so `Linkage` keeps it until every gem is judged, as it keeps which of the distribution's libraries and of the Visual C++ runtime's DLLs the gems need. Only a need that would be refused otherwise borrows a DLL, so the build doesn't warn of one that the runtime or `visual-c-runtime` gives the app.

`Linkage::DllsToLoad` knows which DLLs have to be loaded, and words the one warning for them all. `Linkage` tells it which file needs which DLL, of the same gem or another, wherever a gem's file meets the need. From that it finds the gems that need another's DLL, and follows what their files need, from DLL to DLL. A dependency's DLL can need another of its own gem, which nobody would load if the warning were silent about it, though that gem needs nothing of any other. The DLLs come in the order that loads them, since someone who loads them by hand needs that order. It leaves out [the extension of a dependency](#a-dll-that-is-a-gems-extension), and doesn't follow what that one needs. What a program needs isn't noted, as nobody can load it for the program. What a DLL needs always is, though only a program may load that DLL, since no file says which process does.

`AppGems` knows which gem depends on which and `Linkage` knows the loaders, so `AppGems` has `Linkage` read every gem, then judges each beside those it depends on.

A developer who forgot to declare a dependency learns of it only from the refusal. So where a declared dependency's library would count, `BorrowableRefusals` words the refusal, in place of `Refusals`: not for a program, and on macOS only for an `@rpath/` need. `LoadedLibraries` has the second of these rules, since it has the names, and `NothingLoaded` has the first. Each of its refusals of a library that nothing provides lists the gem's dependencies among those that don't, and says to depend on a gem that carries it. For the C++ runtimes of GCC and Microsoft that comes last, since the other ways don't need another gem to carry them.

Options that lost:

- **One text for every refusal, with a dependency in it.** It would send the developer of a program, or of a macOS file that needs a library by its absolute path, to declare a gem that changes nothing.
- **The name of the app's gem that carries the library.** Two gems can have unrelated DLLs of one name, so the message could name the wrong gem. When no gem of the app carries the library, which is so when the forgotten gem isn't in `Gemfile.lock`, it would have nothing to name.
- **A note after all of the refusals,** as the Windows warning is one for the app. Someone who reads one gem's refusal would have to connect the two.
- **An argument of each of `Refusals`' methods.** Most of them have no use for it.
- **The names as a memory of `Linkage`'s,** filled as it judges each gem. Every caller would have to judge the gems in the order of their dependencies, and a wrong order would refuse a gem that loads.
- **The dependencies' files among the gem's own.** Paths in two gems' folders would mix, so `Dyld` would follow a run path from one into the other, and a refusal would blame a gem for a file of another's.
- **The dependencies' libraries among those the runtime provides** (`provided`). They would count by file name on every system, and for every gem of the app.
- **A verdict for each gem,** with its refusals and its conditions, in place of what `Linkage` keeps. Nobody would have to ask after every gem is judged, but each caller, Android's too, would hold conditions it never reads, and `AppGems` would join them into one warning.
- **The whole list found as each gem is judged,** by following its needs through the files of the gems it depends on. What the system, the runtime, and `visual-c-runtime` give would have to be taken out of it again, for every gem that depends on the same DLL.
- **`GemBinaries` answering which DLLs have to be loaded for its gem.** It holds one gem's files, and the answer is in several gems' and in what the app has besides.
- **A list in Fledge of the gems that load their DLLs,** to keep the warning from them. Each release of a gem could make it wrong, and the app would stop without a warning.
- **A warning for each gem,** beside those of `Floors`. An app with ferro-kdl would print 12, each with the same advice.
- **A refusal that `AppGems` lets pass.** It would have to tell by the words, or by a mark on them, which problems stop a build.
- **A class for each system's loader.** Each would hold one line, since the loaders differ in the name alone, and a yes or no. What else `Linkage` does for one system (`Dyld`'s run paths, what the system provides, what a refusal advises) answers other questions, and a class that gathered it would change for each of them.
- **The rule in `Linkage`, as a branch for each system.** The name was decided in one method for glibc and dyld and in another for Windows, each with its own way to ask the gems.
- **Programs left out as a gem is read,** as files for another processor are. The app would carry a program that can't start, without a word.
- **`Binary` answering the name.** Windows and musl go by the file's name, which a `Binary` doesn't have, and glibc and musl know one file by two names.
- **The gem's own libraries and its dependencies' in one `LoadedLibraries`.** A macOS gem's copy that no run path reaches would then pass, as though something had loaded it.
- **A check of the whole app's files at once,** in place of each gem's. A need that only an unrelated gem meets would pass.

### A dependency's library that doesn't count

A dependency can have a library with the needed file name that `Linkage` doesn't accept. To say "depend on a gem that carries it" would then be wrong, since the gem does, and its developer would look for the fault in the wrong place. So the refusal says which file it is, why it doesn't count, and what would make it count.

`LoadedLibraries#passed_over` finds those libraries, because the rule by which one counts is there: what it passes over can't drift from what it finds. It gives facts, as `PassedOver` values, and `PassedOverRefusals` has the words, so a change to a message leaves the rule alone. Its sentences follow whichever refusal the library gets, a C++ runtime's or that of a copy in the gem that no run path reaches too, since the file name can match in any of them. A program gets none, because no change to the dependency's library would make it count.

Options that lost:

- **`LoadedLibraries#find` with the reason in its answer.** Everything that asks whether a library is there would have to tell a library from a reason, and one that forgets accepts a gem that can't load.
- **`Linkage` comparing the names.** The rule of each loader would be in two places.
- **The sentence from `PassedOver` itself.** Its words depend on the system and on the need, so it would hold both, for one message.
- **More arguments for each of `Refusals`' methods.** Every way to fail would have to add the same sentences.
- **A mark on another Ruby's files among the rest in `GemBinaries`.** That lost [for the judging too](#another-rubys-dlls): whoever forgets to ask takes a DLL that the app can't load.

### A DLL that is a gem's extension

A gem's extension can need the extension of a gem it depends on, as gtk3's needs glib2's `glib2.so`. Ruby loads that one by its path when the gem is required, so requiring the dependency is enough, as on macOS and Linux, and a warning of it would be noise. Whatever it needs in turn is its gem's to load.

A file is an extension when Ruby could load it as one: its name ends with `.so`, and it exports the function `Init_NAME` that Ruby looks up for that name. `Binary` has the names of those functions, since they are in the file, and `GemBinaries` compares them with the file's name, since it has the paths. `DllsToLoad` decides what the answer means, because that depends on whose files it lists DLLs for: a gem's own extension stays in its list, since requiring a dependency doesn't load it.

181 Windows builds of gems on RubyGems.org have 967 libraries, and the rule finds the 443 that are extensions and no other.

Options that lost:

- **The name alone.** sassc 2.4.0 has a `libsass.so` for Windows that it opens with FFI. The app would stop over such a DLL without a warning.
- **The function alone.** Ruby doesn't require a `.dll`, so one with the function, as Cargo writes a Rust extension before it is renamed, still has to be loaded.
- **A need of Ruby's DLL.** 48 of those libraries need it and aren't extensions, such as `ferro_rb_sys_dylib.dll`, which something has to load by its path.
- **The gem's require paths.** A DLL can be in them beside the extension, as Ferro's are, and an extension that the gem's Ruby requires by its path can be outside them.
- **The gemspec's `extensions`.** A precompiled gem's gemspec lists none.
- **The answer in `LoadedLibraries`,** which would then not find such a file. `Linkage` would refuse the gem that needs it.

### Another Ruby's DLLs

A gem compiled for several Rubies has a DLL of one name for each, as ferro-rb_sys has for 4.0 and 4.1, and the app can load only its Ruby's. A file shows which Ruby it is for by the Ruby DLL it needs, and only `Linkage` knows which Ruby is the app's, from what the runtime provides. So `Linkage#read` takes another Ruby's files out of those it judges, as it does another processor's, and a `GemBinaries` that is asked what it carries answers with what the app can load. It keeps another Ruby's apart, for [the refusal that tells of one](#a-dependencys-library-that-doesnt-count). A gem that has the DLL only for another Ruby is refused as one that has none.

A file can also need another Ruby only through a DLL of its gem. Then it could be the other Ruby's, or it could be the app's in a gem that lacks a DLL. The gem's other files tell which: when it has one of the same name that the app can load, that is the one for the app's Ruby. So `Linkage::AnotherRubysFiles` looks at all of a gem's files together, as `Dyld` does. `Linkage` asks it again each time it takes a library from the rest of a git or path gem's folder, since what it took can be what a file lacked.

Options that lost:

- **A test of each file as `Linkage#problems` judges it.** It judges one gem and looks in others for a DLL, so it would have to test again each DLL it finds there. To tell whether another file of the name can load, it would have to judge that one first.
- **`GemBinaries` with every file, and a mark on those for another Ruby.** Everything that asks it for a file would have to ask about the mark too, and one that forgets takes a DLL that the app can't load.
- **No refusal when a need is met only for another Ruby.** A gem that lacks the DLL for the app's Ruby would pass, and the app would stop.
- **`Binary` with the answer.** A file has the name of the Ruby it needs, and not of the app's.
- **The name of the folder, such as `4.1.0`.** It is a habit of gems' authors, and a gem's Ruby can choose by another.

### The oldest system a file runs on

`Floors` reads each file's oldest macOS (a refusal above [the app's](#the-oldest-macos-an-app-runs-on), for a file that Fledge compiled and for one that a gem came with) and newest glibc symbol (a warning above the floor, and the figure `fledge.cfg`, a `.deb`, and an `.rpm` record), and its newest `GLIBCXX` and `CXXABI` symbol versions. The floor is that of the runtime the app is built on (`LinuxFloor`, from `Platform#linux_floor`), since an app runs on no older Linux than its runtime does. Its libstdc++ versions are the newest that auditwheel's manylinux policy of its glibc allows, the policies `Linkage`'s list of system libraries follows. For glibc 2.28 they are `GLIBCXX_3.4.24` and `CXXABI_1.3.11`. openEuler 20.03 has glibc 2.28 and a libstdc++ with no newer version. Debian 10 and AlmaLinux 8 have `GLIBCXX_3.4.25`, so a file that needs it gets a warning although it loads there. Nothing records the libstdc++ need in the app or its `.deb`; an `.rpm` reads it from the files again.

`Linkage#unused` and `ShippedLibraries#unused` say which listed libraries nothing needs, so `fledge.kdl` can't carry stale entries. They answer for the files they saw. `AppGems` drops the answer while it refuses any gem, for its Ruby or its macOS as much as for a library, because another build of that gem can need what this one doesn't. That rule is in `AppGems` since no other part knows of every refusal. `ShippedLibraries` and `AndroidLinkage` drop the answer after a refusal of their own too, which `AppGems` doesn't record as a gem's.

### A listed library that every Linux with glibc has

A project has one `system-libraries` list for glibc and musl, and a library that musl may lack is often one that every Linux with glibc has, such as `libgcc_s.so.1`. `Config#system_libraries` leaves those out when a build for glibc asks it, and `Linkage::System` tells it which they are. So `Linkage`, `fledge.cfg`, the `.deb`, and the `.rpm` all get the list that they would get without the entry, and the app is the same.

On musl, `Config` leaves nothing out, so `Linkage#unused` refuses an entry for what every Linux with musl has. No app for glibc needs such an entry: its compiled files never need musl's C library, and every Linux with glibc has zlib too.

Options that lost:

- **`Linkage#unused` passing over such an entry.** It is the smallest change, and only the refusal would go. The app for glibc would still look for the library when it starts, whether or not a file of the app needs it, and the `.rpm` would ask for it. A build of the `.deb` on a computer with no `dpkg-shlibdeps` would ask the developer for a package in `deb-depends`, for a library that only musl lacks.
- **Each caller leaving them out.** There are four, and one that forgets gives an app that the other three don't describe.
- **`Config::Linux` leaving them out as it reads the file.** It has no platform then, and musl needs the entries.
- **A question to `Linkage` itself.** Reading `fledge.kdl` would load all that judges and reads compiled files, for a question about a name.
- **A list for each C library in `fledge.kdl`.** A project would write GTK's libraries twice, for a difference that Fledge already has in a list.

## Reading compiled files

`Binary` reads files' formats by their first bytes, and reads ELF, Mach-O, and PE files in Ruby, so a file gets the same verdict, in the same words, wherever the app is built. A universal Mach-O file and a Java class file begin with the same four bytes, so `Binary.format_of` reads the word after them too: a universal file counts its parts there (at most 44), and a class file gives its version, which is 45 or more. A class file is no Mach-O file, so `RunPaths` and signing leave it as it is, while a damaged Mach-O file stops the build.

### Reading ELF in Ruby

A Linux computer needs no binutils to build an app with compiled gems. `elftools` is already a dependency, through `patchelf`.

The files are other people's, so `Binary::Elf` trusts no offset or count in one. It refuses a file that begins as an ELF file does and can't be read as one, naming it, where `objdump` passed over some of them as holding no code. `elftools` makes room for as many headers as a file claims and follows its tables wherever they lead, so before asking it for anything `Binary::Elf` checks that the tables a file claims fit in it, caps the libraries and dynamic entries it reads, and ends a file that asks for more reads than any sound one does (`Elf::READS`).

The options weighed:

- **`elftools`,** chosen: one reader for every computer, and no tool to install.
- **The computer's `objdump`,** what Fledge had: GNU's on Linux and LLVM's on a Mac read some files differently. LLVM's prints an address in place of the run path of a file that `patchelf.rb`'s default saver wrote.
- **LLVM's tools on every computer:** one reader, and an LLVM for every developer to install.
- **A reader of Fledge's own:** lost to "reuse before you build" (CONTRIBUTING.md, "Writing code").

### Reading Mach-O in Ruby

`Binary::Macho` reads a Mach-O file with the [ruby-macho](https://github.com/Homebrew/ruby-macho) gem (MIT). The files are other people's, so it checks what a file claims before ruby-macho believes it: the parts a universal file lists must fit in it, and a part counts at most `Macho::COMMANDS` load commands. A load command it doesn't know, as a newer linker writes, is passed over.

A universal file is judged by the part an app loads, the arm64 one, since Fledge's Mac and iOS apps run on no other processor. ruby-macho's `FatFile` lost for this: it copies and parses every part the table lists, however often the table lists one, and fails on the universal static libraries that `lipo` writes.

The options weighed:

- **ruby-macho,** chosen: one reader for every computer, and no tool to install. On 1,143 Mach-O files of a Mac, it gave what Xcode's `objdump -p` gave, but that it lists every processor of a universal file, in less time (macOS 27.2.1).
- **LLVM's tools on every computer:** about 80 MB for each developer to install, and an argument that LLVM may read as a response file.
- **`objdump` on a Mac, and another reader elsewhere:** one file could get two verdicts.
- **A reader of Fledge's own:** lost to "reuse before you build" (CONTRIBUTING.md, "Writing code").

### Reading PE in Ruby

`Binary` takes of a PE file the DLLs its import and delay import tables name, its processor, its subsystem, and, from its export table, the functions that start a Ruby extension. `PortableExecutable` reads the headers, sections, and data directories, for `Binary::Pe::Image`, which finds where in the file an address of a table leads, and for `WindowsResources::Executable`, which rewrites a program and so refuses what reading passes by, such as a signature after the last section. `Binary::Pe` bounds what a file can make it do: at most the 96 sections Windows loads, a capped number of table entries, and a capped name. An export table that it can't read doesn't refuse the file, which may load all the same: Ruby can't find a function there, so the file is no extension. A file that begins with `MZ` and has no byte of zero among its first 64 is text, not a program.

The options weighed:

- **A reader of the two import tables beside the headers Fledge already read,** chosen. It gave the same DLL names, processor, and subsystem as `llvm-readobj` for every PE file of v0.32.0's two Windows runtimes and hundreds of Windows' DLLs, in about the same time. This is the written reason "reuse before you build" (CONTRIBUTING.md) asks for.
- **[pedump](https://github.com/zed-0xff/pedump) 0.7.6:** it parses no delay-loaded DLLs and knows no ARM64 processor, by its source.
- **`llvm-readobj`,** what Fledge had, carried in the Windows runtime: it runs on Windows alone, so a build elsewhere would need an LLVM of the developer's. `test/integration/binary_pe_readobj_test.rb` still compares the two over the runtime's DLLs while the runtime carries it.

## Traps

- **Bundler is process state.** Everything here that evaluates a Gemfile does it inside `Evaluation.at_project`, which sets and restores `BUNDLE_GEMFILE` and resets Bundler's settings and root around it. The fledge process is itself running under the developer's Bundler.
- **What a gemspec prints is not the build's output.** Gemfile and gemspec evaluations run inside `Evaluation.to_stderr`, which points standard output at standard error.
- **A cached file is not trusted by its name.** `GemFetcher` and `Download.save` check every file against its SHA-256, wherever it came from, and a downloaded file lands only once it matches.
- **Credentials stay with their host.** A gem server's login comes from Bundler's settings, goes only to that host (not to a redirect elsewhere), and never into a message.

## What this part doesn't do

- Resolve, update, or install gems for the developer's Ruby.
- Judge a gem by its license. A gem ships whatever its license and whatever its compiled files hold, as long as they can load.
- Use the gems the developer's Ruby installed. Every gem is installed again from its `.gem` file, checkout, or folder, so that what ships is what the lockfile locks, compiled for the app's Ruby.
