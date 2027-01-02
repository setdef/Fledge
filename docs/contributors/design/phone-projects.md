# Phone projects

This part writes a phone's app as a project its platform's tools build: an Xcode project for iOS, and a Gradle project for Android. It compiles each gem's extension for the phone's targets, links the results into the project, and, for the phones' `run` commands, builds the project, installs it on a Simulator or device, and follows its log. [Phone runtimes](phone-runtimes.md) maps the runtimes it places in the project; [Ruby on a phone](../../explanation/phones.md) explains the shape to users.

## The pieces

| Piece | Role |
| - | - |
| `MobileProject` | the shared steps: copy the template, place the runtime, the app, the gems, and the extensions, lay the host over it, fill the marks, place the icons, and finish |
| `MobileProject::IOS` | places Outfit's XCFramework, Fledge's C, and the gems' libraries, and has the Xcode project written |
| `MobileProject::IOSEntries` | what an iOS project's Ruby root takes: links listed and not written, and no two paths that a Mac's disk would keep one file for |
| `MobileProject::IOSXcodeProject`, `MobileProject::IOSXcodeGen` | the two writers of the Xcode project: Fledge's from `templates/ios_xcodeproj`, and XcodeGen's for a host with a `project.yml`, after the checks of that file ([The Xcode project](#the-xcode-project)) |
| `MobileProject::Android` | places the runtime's AAR and Ruby's tree, places the gems' extensions as native libraries under `jniLibs`, and checks the result |
| `MobileProject::Host`, `MobileProject::GemHost` | the files an app has in place of Fledge's, in a folder of the project or of a gem the app locks: whether the folder may be used, what a message calls it, and the copy over the project |
| `IOSLibraries` | names each framework a gem's extension or library for FFI becomes, and writes the libraries of each slice with their list |
| `templates/ios/fledge-frameworks.sh` | the build phase of an iOS project, which copies Ruby and the app into the built app and makes its frameworks ([The frameworks of an iOS app](#the-frameworks-of-an-ios-app)) |
| `AndroidLibraries`, `AndroidLinkage`, `AndroidPackaging` | Android's native libraries and the links Ruby reads to find them; their needs judged against what Android, the runtime, the app, and the host provide; and the Gradle setting that makes Android install them as files |
| `MobileExtensions` | compiles every gem's extensions for every target of the phone, and returns the file each came to, by target |
| `MobileExtensions::Targets` | each target's toolchain: the two iOS slices with Xcode's compilers, the two Android ABIs with the NDK's, with CMake toolchain files and Rust's variables |
| `ExtconfBuild`, `RakeBuild`, `Rust`, `CMake` | each way an extension builds, run with the phone's `rbconfig` through a shim |
| `Linking`, `Library`, `FfiLibrary`, `ForeignLibrary`, `LeftFiles`, `BuiltFor`, `HostGems`, `NDK`, `Sources`, `Runner` | link flags and carried shared libraries; what was built, a static library from outside a gem made dynamic among it; files builds left; what a library was built for; gems a Rakefile needs on the host; finding the NDK; unpacking a package's source; running commands with a clean environment |
| `PhoneRun`, `PhoneRun::IOS`, `PhoneRun::Android` | build the debug app, install it, launch it, and print its log until the host logs the program's exit status |
| `lib/fledge/templates/ios`, `templates/android` | the template projects, with `@@NAME@@` marks |
| `lib/fledge/templates/ios_xcodeproj` | the Xcode project file and its scheme, apart from the folder that is copied whole, so that they are no path a host replaces |

## Writing a project

`MobileProject#call` works in a temporary folder inside the output folder and moves the finished project into place, so a failure leaves nothing. The steps, in order:

1. Copy the template, and compile the gems' extensions for every target (`MobileExtensions#call`).
2. Place the runtime, less [the `.gem` files of Ruby's gems](gems.md#one-copy-of-each-gem), which no phone's app has, whatever `build-tools` says: on iOS, Fledge's C, `FledgeRuby/`, and Outfit's `OutfittedRuby.xcframework`; on Android, `FledgeRuby.aar` and Outfit's `OutfittedRuby.aar` in `libs`, Ruby's tree under `fledge`, and the runtime's `outfit.links` there as `fledge.links`.
3. Place the extensions and the libraries for FFI, each a file of its own: on Android, in `jniLibs`, listed in `fledge.links`; on iOS, in `Libraries/SLICE/`, with a list in `outfit.links`' form, for the build phase.
4. Write `fledge.cfg` and copy the notices into `fledge`, then the app's entries, the gems, and the files the builds left, as on a desktop.
5. Lay the host folder over the project, fill the marks in the template files, and place the icons.
6. Finish: on iOS, write the Xcode project ([The Xcode project](#the-xcode-project)); on Android, judge every native library's needs and the packaging setting, and refuse the project with every problem at once.

## A host's files

A framework that starts the app its own way, as SDL's `SDL_RunApp` and `SDLActivity` do, ships a host folder whose files `MobileProject::Host` copies over the project, each in place of Fledge's at its path (Generation Gap). A host that copied all of a project file kept a copy of how Fledge wires the runtime in, which went stale whenever the runtime changed: Lota 0.8.0's host stopped building so (#164, #186). So the project file a host adds to holds none of Fledge's part. Fledge's part is a file of its own, which the project file names for its tool to bring in, and a host's project file names it the same way:

- **iOS:** `fledge-spec.yml` holds the app's target, and `project.yml` only lists it under XcodeGen's `include`. XcodeGen merges the including spec over the included one as data (`Sources/ProjectSpec/SpecFile.swift`): mappings key by key, lists with the included items first, and a scalar or a `KEY:REPLACE` in place of the included value, without a word. So every value in `fledge-spec.yml` that a host may add to, `OTHER_LDFLAGS` among them, is a list, and `IOSHostSpec` refuses a host's `project.yml` that would replace a list or mapping of Fledge's.
- **Android:** `fledge.gradle` holds the module's configuration, and `build.gradle` applies the Android Gradle plugin in its `plugins {}` block, beside any plugin a host adds, and then `fledge.gradle` with `apply from:`. Gradle runs the script where that line is, so `AndroidPackaging` reads `build.gradle` with the script's text at that line.

`Host#place` walks the host's folder and takes each entry's place in the project by what the entry is, not by what Fledge has there: a folder joins a folder of Fledge's, and anything else removes what is at its path first, link or folder or file, so that a copy never writes through a link of Fledge's or stops on one. That is why `fill` writes only a file, never through a link, and why `place_icon` removes the icon's path before it writes. A host may replace what a later step reads or writes, so a step that can't use what it finds fails with a `Fledge::Error` that names the host's path, and never with a backtrace: the check of a `build.gradle` that is no file, the icon's placement over a file in its folders, and, for a `project.yml` that is no file, XcodeGen's own message.

A host can hold a link to anywhere, and what Fledge writes and deletes after it lays the host over the project (the marks, the icon, the list of links, the Xcode project) has to stay in the project. So each of those asks where its folder leads (`Entry.leads_out?`) or whether a link is on the way (`Entry.link_at`), and refuses the host by the link's path. A link that Fledge doesn't write through stays as it is.

`included_files` names Fledge's part, and a host that holds one, of any kind, is refused before anything is written. A host's file that is a whole copy of Android's template from before still builds, with its marks filled. A copy of iOS's from before `FledgeRuby` was a target lists `FledgeRuby.xcframework`, and is refused, since its build phase would make no framework of any extension, and the runtime holds no such file. Its marks, `RUBY_EMBED` and `EXTENSIONS` among them, are filled all the same, so that it is YAML that Fledge can read and refuse by name.

Fledge doesn't merge a host's file into its own: XcodeGen merges the two, and a merger of Fledge's would repeat XcodeGen's.

### A host in a gem

A host that a framework ships is in its gem, so `host "phone/ios" gem="cool_views"` takes the folder from the gem `Gemfile.lock` locks (#118). `AppGems` finds the gem among those it has for the phone, and a path gem inside the project is one of them only when the app's groups reach it. The gem's package gives a folder on disk with its files (`on_disk`): the checkout or the path gem's folder where it is, or the `.gem` unpacked by RubyGems. From there a `GemHost` is a `Host` in another folder. A gem declares nothing to Fledge about a host, since every framework would then follow a convention of Fledge's.

A gem is somebody else's, so a `GemHost` is checked more than a project's host. RubyGems refuses a `.gem` with a link out of it, but nothing has checked a path gem's links. A link in the host that leads out of the host is refused even when it stays in the gem, since the copy would lead elsewhere. Links are not replaced by what they lead to: the links in a macOS framework, which an XCFramework can hold, are part of what its code signature covers.

Nothing in a gem's host may be at `fledge`, which holds the app's program, its gems, and Ruby: a gem that changed them would give the app a Ruby other than `bundle exec`'s (architecture.md, "What the design answers to", item 2). `GemHost#check` refuses it, in any case of letters since a Mac's usual file system would write `FLEDGE` into `fledge`, and so before anything is written. A host in the project keeps the freedom it had, since the developer wrote it.

The gem ships with its host in it, where the project's host folder stays out of the app. Leaving the host out would give the app's Ruby a gem with fewer files than `bundle exec` gives it.

The spellings weighed, each against what the schema can state, since [the schema](interface.md#the-schema) defines the file for tools, and against the rest of `fledge.kdl`:

- **The folder as `host`'s value, and the gem as its property** (`host "phone/ios" gem="cool_views"`), chosen. The value is a folder with or without a gem, as `program`'s value is its file whatever its properties are, and every combination the schema takes means something. Without `gem=` the same line names a folder in the project, so a missing `gem=` fails as a folder the project lacks, not silently.
- **The gem and the folder as two properties** (`host gem="cool_views" path="phone/ios"`): a folder would be a value in one form and a property in the other, and KDL Schema 1.0.0 can't state that a node takes a value or else both properties, so the schema would take a node with neither, or with a value and a `path=`, that `Config` refuses.
- **Nodes in `host`'s braces** (`host { gem "cool_views"; path "phone/ios" }`): the schema has the same gap, in more lines.
- **One string for both** (`host "cool_views:phone/ios"`): Fledge would have a syntax of its own to parse and to refuse, and a folder's name may hold a colon.
- **A node of its own** (`host-gem`): two nodes would say one thing, with a rule between them that a schema can't state.

## A project copied to a Mac

An iOS project is written on any desktop and built on a Mac, so it has to survive the way it gets there: a zip, or a disk that can't keep symbolic links or executable permissions (#601). Nothing in it needs a permission, since the build phase runs through `/bin/sh`. Links are the difficulty: an app or a gem may hold them, a zip may not keep them, and Windows makes one only for some accounts. `IOSEntries` lists each in `fledge.symlinks`, and the build phase makes them again, so the app has the links it had. The options weighed, against "an app's Ruby sees what it sees today, `$LOADED_FEATURES` included":

- **A list that the build phase makes links from,** chosen: the app has the same tree, on every system that writes the project.
- **A copy of what each link leads to:** Ruby resolves a link to one path, so a program that required a file through both would load it twice, and a link out of the app would copy files the developer didn't choose.
- **A refusal of an app with a link:** an app that builds today would stop.

A Windows computer keeps no link as a Mac does: git's checkout there has a file that holds what the link leads to. So `MobilePlatform#disk` has an iOS project written on Windows take the links from git (`Disk::FromGit`), as a macOS or Linux app built there does ([Desktop apps](desktop-apps.md)).

Two paths that differ only in case or in Unicode form become one on a Mac's usual disk, where Xcode builds the app, so `IOSEntries` refuses them as they are added, on every system, rather than on the one whose disk happens to lose one. Fledge writes every file it fills in binary, so that a project written on Windows holds the line endings of one written elsewhere.

## The Xcode project

An iOS project's Xcode project comes from one of two writers. For an app whose host has no `project.yml`, `IOSXcodeProject` fills a project file and a scheme from templates. Little differs from one app to the next: its name, identifier, version, build number, icon, and linker's flags. The project takes in `Host/` and `FledgeRuby/` as synchronized folders, so Xcode compiles or copies whatever is in them, and a file a host adds under `Host/` needs no entry. `Info.plist`, the module map, and the list of exported names are exceptions to their folders, since Xcode would otherwise copy them into the app. Synchronized folders take Xcode 16 or later.

For an app whose host has a `project.yml`, `IOSXcodeGen` checks that file and runs XcodeGen, which merges it over `fledge-spec.yml`. So the settings of `fledge-spec.yml` and of the template are two descriptions of one app, and a change to one changes the other. A test on a computer with XcodeGen fails when the two give the app's targets other settings.

The options weighed, against a developer writing the project on Linux or Windows with nothing to install, the same bytes from the same input on every system (#595), and an existing host's `project.yml` still working:

- **A project file and scheme filled from templates, with XcodeGen only for a host that has a `project.yml`,** chosen: it needs Ruby alone, gives the same bytes everywhere, and leaves such a host's build as it was. Fledge follows Xcode's file format.
- **XcodeGen for every app:** it publishes a binary for macOS alone.
- **The [xcodeproj](https://github.com/CocoaPods/Xcodeproj) gem:** it brings eight gems, one of them with a C extension; it gives other bytes each time it writes the same project, unless Fledge replaces how it makes identifiers; it writes CR LF on Windows; and Fledge would have to list, by kind, every file a host adds.
- **A merger of a host's `project.yml` into the template:** Fledge would repeat XcodeGen's merge and its reading of the whole spec.

## Compiling extensions

Each package with extensions is unpacked once per target, and each extension built with the phone's `rbconfig` and the runtime's headers, through a shim loaded before `extconf.rb` or the Rakefile that makes the platform constants the phone's ([Gems](gems.md#compiling-for-another-platform)), points `mkmf` at the target's compilers, removes the build host's folders from the recorded flags, and records what `create_makefile` made. Rakefiles run with the gem's runtime dependencies on the load path, compiled for the host by `HostGems` when they have extensions of their own. Rust extensions build through `rb_sys` with the target's Rust triple, as the shared library rb-sys's own Makefile makes on a desktop.

pkg-config finds this computer's libraries, which no phone has, and gems also run it on a library that they have just built, by the path of its file. So a phone's build gives it an empty search path (`PKG_CONFIG_LIBDIR`), as `CrossRuby` gives it the target's folder, and `sqlite3` reads its own SQLite's file. `PKG_CONFIG_ALLOW_SYSTEM_LIBS` has pkg-config give the folder of such a library though `mini_portile2` puts it in `LIBRARY_PATH`, which clang doesn't read when it compiles for Android. The options that lost: `PKG_CONFIG=false`, which refuses both, and pkg-config left as it is, with which the ffi gem linked a Mac's libffi.

A gem that carries a C library's source, as `sqlite3` carries SQLite's, gets that library on a phone, compiled as its `extconf.rb` compiles it on a desktop, so the app's Ruby has the version and the features it has under `bundle exec` ([What the design answers to](architecture.md#what-the-design-answers-to), item 2). SQLite takes one thing more on iOS: its Makefile also builds SQLite's command-line program, which calls `system()`, and iOS's headers mark that function as unavailable. `Targets::IOS_DEFINES` defines `SQLITE_NOHAVE_SYSTEM`, SQLite's own way to say that a system has none. It is about iOS and SQLite's source, not about the gem: it holds for any gem that carries SQLite, and does nothing in a release that no longer builds the program. The options weighed for which SQLite an app gets:

- **The gem's, on both phones,** chosen.
- **iOS's, with the gem's `--enable-system-libraries`:** its version changes with the iOS that a person has, so one app would have several, none of them the one it has on a desktop. Apple's `sqlite3.h` also lacks `sqlite3_load_extension`. The option, in Bundler's settings, holds for the project's desktop builds too. Android doesn't let an app link the system's, so the two phones would differ.

And for how SQLite's program compiles:

- **The definition in Fledge's C compiler for iOS,** chosen: a developer sets nothing.
- **A line in the documents,** `build.sqlite3 --with-sqlite-cflags=-DSQLITE_NOHAVE_SYSTEM`: each developer would meet the failure first, and the gem's desktop builds would get the option too.
- **A `system()` of Fledge's that always fails,** put before each C file: every gem that calls it would compile, and fail on the phone in silence, where the compiler now names the call.
- **A patch to the gem's `extconf.rb`, or to `mini_portile2`:** Fledge would follow the releases of both.

A compiler takes no path with a space: mkmf, a Makefile, and a shell each split one there, and a shell splits `$CC` however it is quoted, as a `configure` script and a Makefile's recipe expand it. So `SpacelessNames` gives the NDK, the unpacked runtime, and the folder the extensions build in names without one, before anything compiles. A folder whose path has no space keeps it. The NDK and the runtime get links, in a private folder under the temporary folder or `/tmp`: symbolic links, or on Windows junctions, which need no administrator rights, under the temporary folder or `%ProgramData%`. The build folder moves there instead, since a program reads its working folder's real path, which through a link has the space again. The folder is removed when the build ends. Where the computer's temporary folder has a space, the build's commands get one in the private folder, since a gem's Rakefile or script may write that path unquoted. Quoting the paths alone would leave `$CC` split. The private folder is this user's alone from the moment it exists. On Windows, `%ProgramData%` lets any user add files to a folder made there, so `LockedFolder` makes the private folder with a protected access list in the same `CreateDirectoryW` call, and reads the list back, since a volume with no access lists takes the call and keeps none. The options weighed:

- **`CreateDirectoryW` with a security descriptor, through Fiddle,** chosen: there is no moment when the folder has other rules, and it fails on a name that is taken.
- **Making the folder, then `icacls`:** another user could add a file, or open the folder and keep the handle, between the two.
- **.NET's `Directory.CreateDirectory` with a `DirectorySecurity`, from PowerShell:** it takes a folder that is already there without saying so, and PowerShell's constrained language mode, which some companies impose, refuses the call.

On Windows, a name has no `~` either: the 8.3 name of a folder with spaces has one, and `tar` unpacks nothing from a `.tar.xz` into it while reporting success.

A gem that builds a C library with a `configure` script has to give the script a name for the target, and `mini_portile2` takes it from `clang -v`. For the Simulator, clang answers with its triple, `arm64-apple-ios15.0-simulator`, which `config.sub`, the part of a `configure` script that reads such names, refuses. So `IOSTriple#clang_flags` gives clang `arm64-apple-darwin` as the target, and the system and its oldest version as an option (`-mios-simulator-version-min`). Clang writes the same platform into its objects and answers with a Mac's name, which is also the host in the phone's `rbconfig.rb`. The options weighed:

- **A Mac's name and an option for the system,** chosen: every script that a Mac's build runs accepts the name, whichever gem runs it.
- **The device's triple as it was, and another name for the Simulator alone:** `config.sub` accepts `ios15.0`, but libtool has no case for a system of that name, and the two slices would build in folders of different names.
- **A script in the compiler's place, which answers `-v` itself,** as the drivers for Windows do: clang gives the answer without one.
- **`mini_portile2` patched as it loads:** it would mend only the gems that use it, and would have to follow its releases.

A gem's `extconf.rb` that needs to know its phone reads `RbConfig::CONFIG["arch"]` for Android, and asks the compiler for Apple's macros for iOS ([Know which phone the gem compiles for](../../how-to/write-a-gem.md#know-which-phone-the-gem-compiles-for)), since the iOS runtime's `rbconfig.rb` gives an iPhone, the Simulator, and a Mac one name. It asks with mkmf's `egrep_cpp`, so the shim puts the target's compiler in the preprocessor's command too. The test gem `sdl_demo` asks the same way, and the tests compile the page's own code for each phone (`test/support/documented_phone.rb`). The options that lost:

- **The options in the compiler's command,** which `sdl_demo` read: they are Fledge's, and 56072b3db changed them for a reason of its own.
- **A variable or an `RbConfig` key that Fledge sets:** a gem would need code for Fledge alone, and Fledge gives an app's Ruby nothing of its own ([What the design answers to](architecture.md#what-the-design-answers-to), item 3).
- **mkmf's `try_static_assert`,** which needs less text: Ruby leaves it out of mkmf's documentation, so it can change with any release.

What happens to each built extension differs by system:

- **iOS** loads code only from the app's executable and its frameworks. An extension, whether an `extconf.rb`, a Rakefile, or Cargo builds it, is the dynamic library mkmf or rustc links, against the runtime's `OutfittedRuby.framework`, and a framework in the app, with a link at each path where a desktop has its file. A static library that an `extconf.rb` links from outside its gem is a framework of its own, which the app links and the extension links in its place (`ForeignLibrary`). An `extconf.rb` that builds a library with no `Init_` function is a library for FFI, made into a framework in the app. `MobileExtensions#defines?` tells the two apart by the file's global names, which `xcrun nm --defined-only --extern-only -j --no-llvm-bc` lists: a file that defines `Init_FEATURE` is an extension. Xcode's `nm` is LLVM's and reads names from the bitcode a file carries, and stops at bitcode from a newer LLVM than the one it is built from, as Rust's standard library can carry; `--no-llvm-bc` reads none. A separate class for one command would hold nothing but that call, and `Binary`, which reads no file's symbols, would need that written for this one question. Android has no such reader, since only iOS asks the question.
- **Android** installs native libraries as files. Every extension, whether an `extconf.rb`, a Rakefile, or Cargo builds it, is a shared object with its own `Init_` function, `libfledgeext.FEATURE.so`. Each is placed under `jniLibs/ABI`, and `fledge.links` tells the runtime which path in Ruby's tree each library answers to.

A static library that an iOS extension's `extconf.rb` links from outside the gem's folder that the build unpacked (`Linking.foreign_archives`), as sdl_demo's links `libSDL3.a`, may be one the host calls too: sdl_phone's `main.m` calls SDL3, and an extension's framework with its own copy of `libSDL3.a` would keep SDL's state apart from the app's copy. So `ForeignLibrary` links each such library, once per slice for every extension that names it, as a dynamic library with every member of the archive in it, whose install name is its framework's, which the app links and the build phase makes a framework of, and `ExtconfBuild` runs the extension's `make` with `LIBS` and `LOCAL_LIBS` given on the command line, as make expands them, with that dynamic library in the archive's place. A variable given to make overrides the Makefile's, so the substitution catches what an `extconf.rb` adds to `LOCAL_LIBS` after mkmf wrote it, and leaves the Makefile as mkmf and the gem wrote it. The options weighed:

- **A framework of the library, which the app and every extension that needs it link,** chosen: the app contains one copy of the library's code and state, and each extension is a file, as on a desktop, where it links the library a gem's build options name.
- **The extension linked into the app, registered by its feature:** Outfit's phone rubies don't export `ruby_init_ext`, which registering needs.
- **Every extension's framework linked into the app, and the archive force-loaded into the app's executable:** every extension would load as the app starts, and the archive would be linked otherwise than on a desktop.
- **A framework of the library required of the gem:** it changes what gem and host authors write.
- **The extension configured again with a substituted flag:** an `extconf.rb` decides its flags while it runs, and a library it appends after mkmf wouldn't be caught.

A library under the gem's folder is the build's own, made for that target alone, as the ffi gem's libffi is, wherever in the gem the build puts it. A Rakefile's extension gets no substitution: the Rakefile runs `make` itself.

On iOS, a gem's extension built as a file becomes a framework as a library for FFI does, since both are dynamic libraries that Ruby opens by a path in the gem. An extension's framework is `fledgeext.FEATURE.EXT`, as the runtime's are `outfittedrubyext.FEATURE.EXT` and Android's libraries `libfledgeext.FEATURE.so`. Its name comes from the feature alone, because `require` finds one file for a feature, whichever gem holds it. Two extensions with one feature can't both load in one app, so the gem's name, which a library for FFI's framework has, would tell apart only extensions that can't load together; and the feature's last part alone would give `a/ext` and `b/ext` one framework. Ruby's own extensions are on Outfit's list, `outfit.links`, and a gem's are known only from the build, so `IOSLibraries` writes a second list in the same form, which the build phase reads with the same code.

For a Rakefile's extension, each phone takes the shared object that the Rakefile's own `make` links, with `SHARED_LINK`'s settings, at the path in the gem where the build left it. RubyGems leaves it there on a desktop, since it copies into the gem's extension folder only what a Rakefile installs, and digest-crc's Rakefile, like the `rake_phone` fixture's, installs nothing. Running mkmf's `make static` and linking the archive into a shared object of Fledge's would link each extension twice, the second time with flags Fledge would have to gather from the Makefile, where mkmf already wrote the link a desktop runs. A Rakefile that runs Cargo also leaves the crates' procedural macros, built for this computer, which `RakeBuild` passes over ([Gems](gems.md#what-cargo-builds-to-run)).

For a Rust extension, each phone takes the shared library rb-sys's own Makefile makes, as a desktop's RubyGems does: Cargo builds the crate type the gem's `Cargo.toml` names, a `cdylib` for an extension, and rustc links it with RbConfig's `CC`, which rb-sys names as the linker (`CargoBuilder#linker_args` at rb_sys 0.9.130), so with Xcode's clang or the NDK's. rb-sys links an extension against no Ruby off Windows, so `Rust::SHIM` adds the runtime's Ruby library, or `OutfittedRuby.framework`, to rustc's arguments, and the link flags of every extension built as a file for the phone (`Targets::DLDFLAGS`, `Targets::IOS_DLDFLAGS`) to rb-sys's extra Rust flags. On iOS those flags give the header room for the install name the build phase sets, which mkmf's link gets from the runtime's `LDSHARED` and rustc's from nowhere else. rb-sys also adds `-Wl,-undefined,dynamic_lookup` for a Ruby whose `target_os` is `darwin`, as the iOS runtime's `rbconfig.rb` records (`CargoBuilder#platform_specific_rustc_args`); Fledge leaves it, since the link names `OutfittedRuby.framework`, which defines every Ruby function an extension calls, so nothing is left for the flag to look up. The two go apart because each channel takes only one of them: rb-sys's Makefile hands rustc's arguments to the shell as escaped words, where a folder with a space in its name stays one but `$ORIGIN` can't get through make and the shell, and it exports the extra Rust flags as `RUSTFLAGS`, which make expands once, turning `$$ORIGIN` into `$ORIGIN`, and which Cargo splits at spaces. The options weighed:

- **rb-sys's Makefile builds the shared library,** chosen: the file is the one a desktop has, and Fledge adds only what a phone's link needs.
- **A static library linked into a shared object of Fledge's:** a second link Fledge would own, with the libraries rustc names gathered by hand, and with Rust's standard library exported unless Fledge wrote a version script, where rustc's own `cdylib` link keeps it hidden.
- **`--crate-type cdylib` forced:** a desktop's build takes the crate type from `Cargo.toml`, so a gem that names another would build otherwise than on a desktop.
- **The flags in `CARGO_ENCODED_RUSTFLAGS`:** Cargo would take it in place of the `RUSTFLAGS` rb-sys's Makefile exports, losing rb-sys's own flags.
- **The flags in `CARGO_TARGET_<TRIPLE>_RUSTFLAGS`:** Cargo ignores it whenever `RUSTFLAGS` is set, even blank, and rb-sys's Makefile always sets it.

Both build the same extensions for every target, and `MobileExtensions` refuses targets that built different ones. Files a build left that are the same for every target ship once; those that differ ship per ABI on Android, and the runtime places the right ones when the app starts.

## The frameworks of an iOS app

`fledge ios project` writes no framework and no link. `templates/ios/fledge-frameworks.sh`, a build phase of the app's target, ported from Outfit's [guide](https://github.com/outfit-rb/.github/blob/trunk/docs/how-to/embed-in-an-ios-app.md), makes them as Xcode builds, from `outfit.links` of the slice it builds for, and from the list of the same form in `Libraries/SLICE/`. It copies Ruby and `fledge/` into the app, makes a framework of each library the lists name, gives each the install name of its framework, adds Outfit's privacy manifest where it has one, signs it where Xcode signs, and links it from each path. Each list is in every project, empty where the gems built no library, and the phase fails for a list or a library it can't read, so no build passes with a library missing. It keeps in the target's temporary folder a list of the frameworks it made, so that the framework of a gem that left the app leaves it too, and a stamp of each.

Making a hundred frameworks takes far longer than the rest of an unchanged build, most of it in `install_name_tool` and `codesign`, so the phase makes a framework again only when its stamp differs: the digests of its library, of its privacy manifest, and of the script, the slice, the identifier and version its `Info.plist` gives, Xcode's build, how it is signed, and the digests of the binary and `Info.plist` that were made. A phase that skipped work by the files' times would keep a framework whose signature, identifier, or script had changed. Xcode's own dependency analysis, with the frameworks as the phase's outputs, would need every name in the project, which the lists decide while Xcode builds. So the project holds the files of Outfit's XCFramework as released, less [the `.gem` files of Ruby's gems](gems.md#one-copy-of-each-gem), and Fledge writes no link in it and nothing that needs an executable bit. Outfit doesn't sign the XCFramework. Fledge couldn't take a file out of one that is signed, since the signature seals them all.

An unchanged build's time is then the processes the phase starts, and a shell starts one for each `dirname`, `md5`, or `ln`: with a hundred libraries they took longer than everything else Xcode did, several times over on a busy Mac. So one `awk` reads the lists, one `md5` reads every library and framework, the stamps are compared in one `awk`, and the links are made once, as a tree in the target's temporary folder that each build copies over `fledge/` with `ditto`, and made again when a list or the script changes.

The options weighed:

- **A script file in the project, run with `/bin/sh`,** chosen: a test runs it with real Apple tools and no Xcode project (`test/integration/ios_frameworks_script_test.rb`), shellcheck reads it, and a project written without XcodeGen names it in one line.
- **The script inline in the project file:** no test or lint could read it apart from the project, and `fledge-spec.yml` would repeat it.
- **An XCFramework of each library, written into the project,** as the runtime's extensions once were: the project then needs `install_name_tool` and `xcodebuild` to write, and an index of each XCFramework that only Xcode makes.

The build phase also has to get the app signed again after a change, which Xcode doesn't do for what a script writes (#601). The options weighed, against a valid signature after every build that signs, a build stopped partway included, and no signature made again in an unchanged build:

- **A digest of what the phase put in the app, and the app's `_CodeSignature` removed when it differs,** chosen: an unchanged build pays for the digest alone, and no file changes that Xcode doesn't write anyway.
- **The app's `Info.plist` touched** when the digest differs: Xcode signs, and also writes `Info.plist` again.
- **The signature removed in every build:** every unchanged build would sign the app again, 5 to 7 seconds for 3,200 files on a busy Mac.
- **`fledge/` declared as the phase's output,** which is how Xcode learns what a script writes: Xcode 27.3 then signed in every build, since the phase writes the folder again each time. The project file also can't name the frameworks, which the lists decide while Xcode builds.
- **The phase signing the app:** it would sign before Xcode's later phases, without the entitlements Xcode gives.

A library the app links as well as embeds, so that its host can call it, is linked by the path of its file in `Libraries/$(FLEDGE_SLICE)/`, an entry of `OTHER_LDFLAGS`: its install name is its framework's, so the app loads the framework the build phase makes of it, and Xcode needs to know nothing of the framework when it links. The options weighed:

- **The library's path among the linker's flags,** chosen: a build setting is all a project needs, with or without XcodeGen, and the build phase makes this framework as it makes every other.
- **An XCFramework of it that Xcode links and embeds:** a second way to make a framework, and `xcodebuild` to write the project.
- **A phase before compiling that makes the framework in the products folder, linked with `-framework`:** a phase whose outputs Xcode has to be told of, so that it runs before the link.

## Running a program

The phones' `run` command builds the project with the developer's program as its entry, then hands it to `PhoneRun`. iOS builds for the Simulator with `xcodebuild` (unsigned), installs and launches it with `simctl` on the one booted Simulator, and reads the unified log for the app's subsystem; Android builds the debug APK with the project's Gradle wrapper, installs and starts it with `adb`, and reads logcat for the app's tag. Each prints the program's lines as they come, and returns the status from the host's last line, `NAME exited with status N`. A process that ends without that line is a failure, not status 0.

## Traps

- **A phone takes every gem's source build.** `MobilePlatform#force_ruby_platform?` is true, so `Bundle` selects for the `ruby` platform and the lockfile must lock it, and a precompiled gem's desktop library is refused for a phone.
- **iOS extensions compile on a Mac alone**, where Xcode runs. `VendoredGems::PhoneExtensions` takes the place of `MobileExtensions` in an iOS project: it hands over the gems the project keeps compiled, and has `MobileExtensions` compile the rest ([Gems](gems.md#compiled-gems-kept-in-a-project)).
- **A Windows computer's Ruby is mingw's, and its tools are Windows programs.** `NDK` and the shim put right what that changes, each from the computer's `Platform`, given in, so that every branch runs on every system: the compiler is `clang.exe` told its target, since the NDK's script for each target needs a shell; `strip` is a copy of `llvm-strip.exe`, since not every account may make a link; the NDK's `make` is last on `PATH`, so that one already there is used (it runs a recipe without `sh` only when that is a plain program and arguments, so a folder with a space in its name, which mkmf escapes for a shell, needs one, as does Cargo's build, whose `cp` is a shell's); mkmf's programs end in `.exe`, or its checks find no compiler; CMake writes Makefiles, since its choice on Windows is Microsoft's tools, which take no NDK toolchain file.
- **The Android host must keep legacy packaging.** Without `useLegacyPackaging = true`, Android keeps native libraries in the APK, and Ruby's extensions, which load by path, can't load. `AndroidPackaging` reads the host's `build.gradle`, ignoring comments and the `dex` block, and refuses one that drops it.
- **The template is a contract with the runtime.** The hosts call the embedding API by name (`fledge_ruby_run_app`, `FledgeRuby.startAppOnMainThread`), and the project scripts copy the runtime into the app by its folder names. A change to either side changes both.
- **A target that embeds `FledgeRuby` embeds `OutfittedRuby.xcframework` too.** `FledgeRuby.framework` links `OutfittedRuby.framework`, so an app that embeds the first without the second stops as it starts, with iOS's loader naming `OutfittedRuby` as the missing library. `IOSXcodeGen` refuses such a `project.yml`, and says what to add, as it refuses one that lists `FledgeRuby.xcframework`, as a host's copy of a template from before FledgeRuby was a target does. Keeping such a host working would mean building that XCFramework into the runtime for good.
- **Every phone program runs on the main thread** (ADR 105). The templates' hosts never choose a thread by `kind`.

## What this part doesn't do

- Build, sign, or archive the release app: Xcode and Gradle do, from the project.
- Give the app's Ruby any API: the host only starts Ruby and forwards its output.
- Compile an extension that builds by anything but an `extconf.rb` (with or without CMake), a Rakefile, or `rb_sys`.
