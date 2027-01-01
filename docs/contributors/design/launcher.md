# The launcher

The launcher is the C program a person runs: every desktop app's program is a copy of it, renamed. It finds its app, reads `fledge.cfg`, checks what the app needs from the system, hides the person's Ruby settings, and starts the runtime's CRuby on the app's program, in its process, as Ruby's `main.c` does (ADR 001). Its source is `runtime/launcher`; it is compiled when a runtime is built, never by `fledge build`.

## The files

| File | Role |
| - | - |
| `unix.c` | the launcher for macOS and Linux: `main`, the start sequence, and Ruby's embedding |
| `windows.c` | the launcher for Windows: the same sequence in wide characters, with Ruby's DLL loaded at run time |
| `ruby_api.h` | the eight functions of Ruby's that a launcher calls, each through a pointer |
| `loaded_ruby.c` | points them at the runtime's shared `libruby`, which a macOS or Linux launcher loads from `lib/` when it starts, by the name the runtime's build compiles in |
| `config.c` | parses `fledge.cfg`, shared by every launcher and by the runtime's `ruby` |
| `bundler.c` | the Ruby snippets the launcher evaluates: requiring Bundler, `bundler/setup`, putting the runtime's `bin` on `PATH`, and restoring the environment |
| `scrub.c` | which environment variables are set aside: names that start with `RUBY`, `GEM_`, `GEMRC`, `BUNDLE_`, `BUNDLER_`, or `RI_FORCE_PATH_FOR_DLL`, in any case on Windows |
| `darwin.c`, `linux.c` | the launcher's path; on Linux, checking system libraries and typelibs in a child process |
| `documents.c` | on macOS, the paths of the documents Launch Services opens the app with |
| `relaunch.c`, `windows_relaunch.c` | the runtime's `ruby`: running an app's program through its launcher |
| `ruby_main.c` | the runtime's `ruby`: Ruby's `main.c`, with Fledge's relaunch called first |
| `launcher.h` | what these share, and the exit statuses |
| `windows.manifest`, `windows.rc` | the Windows launchers' manifest: run as invoker, and long paths |

Code adapted from Ruby's `main.c` sits between SPDX snippet comments under Ruby's license; the rest is Fledge's.

## The start sequence

Each step either succeeds or ends the process; when the launcher ends it, it does so with a message naming the program and an exit status from `launcher.h`:

1. **Find the app.** The launcher's path, links resolved, is the app's root; its file name (without `.exe`) is the program's name.
2. **Read `fledge.cfg`.** `fledge_parse_config` takes the top-level keys and the section named for the program, ignoring ASCII case. It refuses an unknown key, a key given twice, a path that could leave the app folder, and a value that isn't the shape its key takes.
3. **Check the system,** before Ruby starts, so a missing piece is named in a sentence rather than a load error: on Linux, each `system_libraries` library by `dlopen` and each `system_typelibs` typelib through GObject introspection, both in a child process; on Windows, each `visual_c_runtime` DLL in System32; on macOS, that the Mac is no older than `macos_minimum`. A failed check exits 72 (`EX_OSFILE`).
4. **On Windows,** limit DLL search to the defaults and the runtime's `ruby\bin`, set the process's AppUserModelID to the program's identifier, and load Ruby's DLL from `ruby\bin`.
5. **On macOS,** for a bundle that declares document types, wait up to 15 seconds for Launch Services' first Apple event, and collect the paths it lists.
6. **Set aside the environment** that would change Ruby, RubyGems, or Bundler (`scrub.c`), and set `LC_CTYPE` from the environment, as Ruby's `main.c` does.
7. **Find Ruby's functions.** A macOS or Linux launcher loads libruby from `lib/` and runs from any folder, since Ruby takes its prefix from the folder `lib/` is in.
8. **Start Ruby** on `app/ENTRY`, with `--disable=rubyopt` and `--` before it, the person's arguments after it, and then the Apple event's paths.
9. **Before the program runs,** with Ruby initialized: pin RubyGems' paths, put the runtime's `bin` first on `PATH`, and, when `fledge.cfg` has a `gemfile`, require the app's Bundler and run `bundler/setup` with the app's Gemfile and `.bundle/config`, frozen. Then hand the set-aside variables back, as described next.
10. **Run the program,** and return its status.

## A loaded libruby on macOS

The macOS launcher opens `ROOT/lib/libruby.4.1.dylib`, where ROOT is the folder of the launcher's real path, as on Linux. Three things about that library are particular to macOS: where it is in a bundle, how a gem's extension finds it, and the signature it carries.

**In a bundle,** the launcher is `Contents/MacOS/NAME`, and `MacBundle` links `Contents/MacOS/lib` to `Contents/Resources/lib`, as it links the runtime's other folders, so the launcher opens the library by the same relative path in a folder and in a bundle. dyld records the library by its real path, and Ruby takes its prefix from there, so an app's `RbConfig::CONFIG["prefix"]` in a bundle is `Contents/Resources` (macOS 27.2.1). Ruby's `$LOAD_PATH` entries are real paths already, so the launcher doesn't rename them. On 2026-12-13, with the launcher of 967b8de6, which has no renaming, a windowed app's `$LOAD_PATH` and `$LOADED_FEATURES` held only real paths when it was started directly, through a symbolic link to its folder, by Launch Services, and from folders named `bin` and `lib` (macOS 27.2.1). The built-app tests and the parity check can't show it: the parity check reads a path through a bundle's links as the real one. Options that lost:

- **libruby linked at load time, found through the launcher's run path.** dyld would end a process whose libruby is missing before the launcher could say which file is missing.
- **libruby in `Contents/Frameworks`,** where Apple's guide puts a bundle's libraries. Ruby takes its prefix from libruby's folder, so the runtime's `lib/ruby` would have to move with it, and a bundle would no longer hold the runtime as a folder app does.

**A gem's extension** that mkmf links lists libruby as `@rpath/libruby.4.1.dylib`, as the extensions in Outfit's ruby do, and has no `LC_RPATH`: Outfit's `rbconfig.rb` has `RPATHFLAG = ""`. dyld takes the libruby already loaded under that install name, so `require "openssl"` works in a launcher without a run path (macOS 27.2.1), and the extension doesn't depend on the launcher's. An extension linked with `-undefined dynamic_lookup` that doesn't list libruby finds Ruby's functions because the launcher opens libruby with `RTLD_GLOBAL`. The option that lost was rewriting each extension's install name to a path, which would change Outfit's files, so the license audit would no longer take them as Outfit's, and gems' files, which ship as their build left them. At d1763032, on arm64 macOS, a launcher that loaded a shared libruby built from the second preview of Ruby 4.1 by path ran a program, `openssl`, `psych`, `fiddle`, and a gem's C extension once libruby and every extension named libruby as `@rpath/libruby.4.1.dylib`, and failed at the first extension while they named `@executable_path/../lib/libruby.4.1.dylib`.

**The launcher's run path** is `@executable_path/lib`, as Outfit's `bin/ruby` has `@executable_path/../lib`, because dyld searches the program's run paths for a library that Ruby opens by its bare name, such as `Fiddle.dlopen("kernel32.dll")` in the `win32-registry` gem. Without it, the parity check found that search, and the error that lists it, differ from `ruby main.rb`'s. In a bundle the run path leads through the `lib` link, so dyld spells the folder `Contents/MacOS/lib`, and the parity check reads a path through a bundle's links as the same path in the prefix (`Parity::Reports.bundle_links`).

**The signature.** Outfit signs its libruby ad hoc, with no Team ID. Under the hardened runtime, dyld refuses a library unless it carries the process's Team ID or Apple's, and an ad hoc signature carries none, so a launcher signed ad hoc with the hardened runtime fails to open libruby ("mapping process and mapped file (non-platform) ...") whether or not libruby is signed ad hoc again; with `com.apple.security.cs.disable-library-validation`, which `templates/macos/entitlements.plist` holds so that Ruby can load a library a gem brought, it opens it (macOS 27.2.1). So:

- **Without `--sign`,** the launcher keeps the runtime's ad hoc signature, which has no hardened runtime, and dyld doesn't check libruby's.
- **With `--sign -`, or any identity without a Team ID,** `MacSigning` signs libruby with the rest of the app's Mach-O files, and the entitlement lets the launcher open it.
- **With a Developer ID,** `MacSigning` signs libruby with the developer's identity, the launcher's, so the two carry one Team ID, which library validation accepts by Apple's rule; the entitlement is there besides, unless the project turns it off. No Developer ID signature was tried.

Options that lost: leaving libruby with Outfit's signature in a signed app, which Apple's notary service doesn't take, since it needs every Mach-O file signed with a Developer ID and a timestamp; and taking the entitlement out once libruby carries the app's Team ID, which would stop an app signed ad hoc and a gem's library signed by someone else.

## The program runs as ruby runs it

The launcher's job is that the program can't tell it from `ruby main.rb` under `bundle exec`. Three choices carry that:

- **Ruby runs in the launcher's process,** started with `ruby_options` and `ruby_run_node` on the same kind of argument vector the `ruby` program builds, on the process's main thread. Signals, exit statuses, `$0`, and `Process.pid` are the program's, and Ctrl-C ends it as it ends `ruby`.
- **Bundler is set up as `bundle exec` sets it up,** with Bundler's `bundler/setup`, the app's settings file, and the lockfile frozen, so the load path, `ENV`, and `Bundler.settings` are Bundler's answers. A lockfile that lists another Bundler gets that Bundler from the app's gems.
- **The person's environment reaches the program as `bundle exec` leaves it.** The variables set aside before Ruby started go back into `ENV` and into Bundler's `ORIGINAL_ENV` after setup, through Bundler's `EnvironmentPreserver`. So `Bundler.with_original_env` and child processes see the person's settings, while the app's gems were set up without them.

Some differences stay, on purpose, and Parity records each one with its reason and the platforms it holds on, so that its check fails on any other ([Parity](parity.md), "Justifications"). The locale isn't one of them. On macOS, Linux, and the phones, the launcher, the runtime's `ruby`, and the phone runtimes take `LC_CTYPE` from the environment as `ruby` does, so a program started with no locale reads text, paths, and arguments in the encoding `ruby main.rb` would: US-ASCII where the C library's default locale is C, as on macOS, glibc's Linux, and iOS, and UTF-8 on Android, whose C library takes C.UTF-8 whatever the environment says. On Windows, the launchers and the runtime's `ruby.exe` and `rubyw.exe` keep the system's ANSI code page, as a plain `ruby.exe` does. Choosing a UTF-8 locale in place of C, as Python does (PEP 538), or declaring UTF-8 as the ANSI code page in the manifest, would let Bundler, the program's code, and a gem's narrow Windows calls, such as ffi's `LoadLibraryExA`, work in a folder named outside ASCII where `ruby main.rb` fails, and would give the program encodings that `ruby` doesn't give it. So the code the launcher runs before the program works in bytes, in any locale (`bundler.c`). What follows is accepted, and isn't a fault to fix in Fledge ([#451](https://github.com/setdef/Fledge/issues/451)): an app with a `Gemfile` whose name or folder is outside ASCII, such as `Café` or one in `José/`, stops in Bundler when it starts with no locale, as by a double-click on a Mac. Bundler stops so with any Ruby in such a folder ([Ruby's Bug #15993](https://bugs.ruby-lang.org/issues/15993)). Parity justifies others, such as a path spelled as Windows spells it, Bundler's spelling of the Gemfile's path, and the person's gem folder; `test/parity_test.rb` has a test for each.

## The folders Windows searches for DLLs

For a DLL that a gem's extension needs, Windows searches System32 and the runtime's `ruby\bin`, where a plain `ruby.exe` has it search `PATH` too. What a gem carries elsewhere, the gem's Ruby or the program has to load by its path ([Windows: the DLLs that a gem's extension needs](../../how-to/native-gems.md#windows-the-dlls-that-a-gems-extension-needs)). Options that lost:

- **Searching `PATH`,** as `ruby main.rb` does under such a Ruby. Any program the person installs can add a folder there, and a DLL in it with the name that an extension needs, such as one of another Ruby's, could get into the app. So a gem that only adds its folder to `PATH` works under that `ruby main.rb` and stops in the app.
- **Adding each folder of a gem that has a DLL.** A gem can have DLLs of one name in several folders, each for another version of Ruby, as ferro-rb_sys has for 4.0 and 4.1, and the launcher can't tell which one the gem's Ruby would choose. `ruby` doesn't add those folders either, so a gem that leaves its DLL for Windows to find would work in an app and nowhere else.

A program or a gem can still add a folder with `AddDllDirectory`.

The limit is the process's. A program that the app starts inherits `PATH`, and Windows searches it for that program's DLLs as usual.

## The runtime's `ruby`

A program that starts `RbConfig.ruby` on its program file, to restart itself or run a sibling program, would get a bare Ruby without the app's gems. `ruby_main.c` calls `fledge_relaunch` first: when the first argument is a file that one of the app's programs runs, according to the `fledge.cfg` two folders up, it executes that program's launcher instead, with the rest of the arguments. Any other script, or an option before the script, runs as plain `ruby`. On Windows, `windows_relaunch.c` finds the launcher by a mark compiled into it, so that it runs no other program in the folder in the launcher's place.

## A program that runs on the Ruby of the app around it

A launcher can run Fledge from an app's `tools/fledge` folder, on that app's Ruby. The folder is laid out as an app's: the launcher, named `fledge`, a `fledge.cfg`, and an `app` folder with Fledge's code. It has no Ruby, and its `fledge.cfg` has the key `ruby`, whose only value is `../..`.

A launcher must never run a Ruby that isn't its app's, and a path that leads out of the launcher's folder could break that rule as soon as someone copies the folder. From `/usr/local/bin/fledge`, two folders up is `/usr/local`, whose `lib` may hold a libruby. So the launcher takes the folder two up only when its own folder, by its real path, is that folder's `tools/fledge` and that folder has a `fledge.cfg`. Otherwise it ends with status 66 before it loads anything.

The start sequence is the same for such a program, but the launcher takes Ruby's library, and on Windows `ruby\bin`, from the app around it. The other steps need no rule of their own. Those for system libraries, the AppUserModelID, and Bundler each depend on a key that its `fledge.cfg` doesn't have. On macOS, the program's main bundle is its folder, not the app's bundle, so it declares no document types and doesn't wait for documents (step 5). The person's `RUBYOPT`, `RUBYLIB`, and `BUNDLE_GEMFILE` are set aside as for any app, which is why a launcher starts Fledge there.

Options that lost for where Ruby is:

- **A `ruby` key that takes any path.** A changed or copied `fledge.cfg` could then lead the launcher to any Ruby on the computer.
- **No key, with Ruby always looked for two folders up from a folder named `tools/fledge`.** Someone who unpacks the Fledge app into `~/tools/fledge` has a launcher in a folder of that name with its Ruby beside it.
- **A second launcher, compiled for this place.** Each runtime would hold another program to build, harden, sign, and audit, to do what one key does.
- **The app's Ruby program, `bin/ruby`, started on Fledge's script.** `bin/ruby` reads the person's `RUBYOPT`, and a file it lists that Ruby can't load stops Fledge before its first line.

Options that lost for the start sequence:

- **Only the steps Fledge needs, in a sequence of its own.** It would be a second sequence to keep in step with Ruby's `main.c`, on Unix and on Windows.
- **A Gemfile for Fledge, set up by Bundler as an app's is.** Bundler would look for Fledge's gems in the app's gem folder, so they would have to go there, among the gems that the app's program loads.

## Exit statuses

| Status | Name | When |
| - | - | - |
| 66 | `FLEDGE_EXIT_NO_APP` | `fledge.cfg` or the program's file is missing, `fledge.cfg` has no section for the program, or a program that runs on the Ruby of the app around it isn't in that app |
| 70 | `FLEDGE_EXIT_SOFTWARE` | anything else that stops the start: a damaged `fledge.cfg`, a missing file of Ruby's |
| 72 | `FLEDGE_EXIT_OSFILE` | a system library, typelib, or Visual C++ DLL the app needs is missing, or the Mac's macOS is older than the app's |

The phone runtimes use 66 and 70 with the same meanings.

## Traps

- **`fledge.cfg` has readers beside the launcher.** `Assembly.launch_config` writes it, and `config.c` (and the phone runtimes) read its keys. `AppAround` and `install.sh` read some of its keys and comments, so a change to either kind of line changes them too. An old launcher refuses an unknown key by design.
- **The launcher can't rely on Ruby until step 9.** Everything before runs as plain C, writes its messages to standard error (on Windows, through the console's wide-character API when there is one), and must not allocate Ruby objects.
- **Restoring the environment is Bundler's business.** The snippet in `bundler.c` uses Bundler's `EnvironmentPreserver` and its key list, and on Windows re-spells variables whose case Windows folded, so that a Bundler change to either is a launcher change.
- **The relaunch looks two folders up.** It assumes the runtime's layout, `PREFIX/bin/ruby` beside `PREFIX/fledge.cfg`, or a Mac bundle's `Contents/MacOS` beside `Contents/Resources`.

## What the launcher doesn't do

- Unpack anything, or mount a file system: it runs from the folder as it is.
- Choose a Ruby: it runs the runtime beside it, or [the one of the app around it](#a-program-that-runs-on-the-ruby-of-the-app-around-it), never one on `PATH`.
- Read `fledge.kdl`, or anything of the project but the entry in `fledge.cfg`.
