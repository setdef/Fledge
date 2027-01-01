# Differences from `ruby main.rb`

An app's Ruby behaves as it does under `ruby main.rb`, or `bundle exec` for a project with a `Gemfile`: the same requires, globals, `ENV`, standard library, and gems. This page lists every difference your program's code can observe, on each platform, with what it sees, where it holds, and what to do about it. Each comes from what the app needs on the computer of the person who runs it, from the build of Ruby a runtime is made from, or from what a phone forbids. Any difference this page doesn't list is a bug in Fledge: report it on [the Fledge forum](https://forum.setdef.com/c/fledge), with the code that shows it.

An app built on its platform's [opt-in runtime](fledge-kdl.md#opt-in-components) has the same differences as one built on the default runtime, and no others.

"`ruby main.rb`" here means your program run from your project's folder, by the Ruby you build with, in a terminal. The examples use the app `greet` from [the tutorial](../tutorial.md), built on x86-64 Linux into `dist/greet-x86_64-linux`.

## Summary

| Difference | What your code sees in the app | Where |
| - | - | - |
| [The program's path](#the-programs-path) | `$0`, `__FILE__`, and `$PROGRAM_NAME` are absolute paths | every platform |
| [The gems' `.gem` files](#the-gems-gem-files) | `Gem::Specification#cache_file` returns the path of a file that isn't there, `gem pristine` downloads it, and Bundler can't copy it into a `vendor/cache` | every platform |
| [The person's Ruby settings](#the-persons-ruby-settings) | `RUBYOPT`, `RUBY_YJIT_ENABLE`, and the like are in `ENV` but changed nothing at boot, so `$VERBOSE` is `false` under `RUBYOPT=-W0` | desktops |
| [The gem folders](#the-gem-folders) | `Gem.path` and `Gem.dir` name the runtime's gem folder alone | desktops |
| [Fledge's RubyGems defaults](#fledges-rubygems-defaults) | `$LOADED_FEATURES` lists `rubygems/defaults/operating_system.rb` | macOS, Linux, phones |
| [`ruby` and gems' commands on `PATH`](#ruby-and-gems-commands-on-path) | `ENV["PATH"]` starts with the app's Ruby's `bin` folder | desktops, Android |
| [Symbolic links in a wheel or an npm package](#symbolic-links-in-a-wheel-or-an-npm-package) | An app installed from a wheel or an npm package holds copies in place of links, and Ruby's library under one name | desktops |
| [A Ruby started on the app's program](#a-ruby-started-on-the-apps-program) | `RbConfig.ruby` run on the app's program starts the app again, through its launcher | desktops |
| [bootsnap and msgpack](#bootsnap-and-msgpack) | neither gem is installed | macOS, Linux |
| [Bundler's settings](#bundlers-settings) | `Bundler.reset!` brings back the app's frozen settings, and `bundler/feature_flag.rb` never loads | apps with a `Gemfile` |
| [Gem groups](#gem-groups) | a gem of a group other than the default raises `LoadError` | apps with a `Gemfile` |
| [What a gem's build writes for itself](#what-a-gems-build-writes-for-itself) | a compiled gem's folder has no `Makefile`, logs, objects, static archives, or debug symbols of its build, and no procedural macros or build scripts of its Rust crates | apps with a `Gemfile` |
| [The gemspec](#the-gemspec) | the project's gemspec is the evaluated one, and none of its code runs | apps with a gemspec |
| [Bundler's variables spelled otherwise](#bundlers-variables-spelled-otherwise) | `ENV` spells `BUNDLE_GEMFILE` as Bundler does | Windows, apps with a `Gemfile` |
| [RubyInstaller's start-up](#rubyinstallers-start-up) | Windows' DLL search leaves out `PATH`, `RUBY_DLL_PATH`, and MSYS2, and RubyGems sets no `GEM_HOME` | Windows |
| [Ruby built from source on Windows](#ruby-built-from-source-on-windows) | `RubyInstaller` is not defined, nor `RubyVM::ZJIT`, nor `Integer::GMP_VERSION` without GMP, and `require "openssl"` sets `SSL_CERT_FILE` | Windows |
| [The AppUserModelID](#the-appusermodelid) | the process has the app's identifier as its AppUserModelID | Windows |
| [Documents opened on macOS](#documents-opened-on-macos) | `ARGV` ends with the documents the app was opened with | macOS, windowed apps that open files |
| [On both phones](#on-both-phones) | another `RUBY_PLATFORM`, `$stdout` writing each line as printed, and more | iOS, Android |
| [On iOS](#on-ios) | no program starts, `IO.popen` and backquotes return `""` in place of raising, and Ruby has no JIT | iOS |
| [On Android](#on-android) | `HOME` is set, and no file the app writes runs | Android |

## Every platform

### The program's path

`$0`, `__FILE__`, and `$PROGRAM_NAME` hold the absolute path of the program in the app, such as `/tmp/elsewhere/greet-x86_64-linux/app/main.rb`, where `ruby main.rb` gives `"main.rb"`, as you typed it. In an app with a `Gemfile` whose program is `exe/greet`, `bundle exec ruby exe/greet` gives `"exe/greet"`, and the app gives the absolute path. In a windowed macOS app, the path is inside the bundle, under `Contents/Resources/app`. A person may start the app from any folder, so the launcher runs the program by its absolute path, as `ruby /path/to/app/main.rb` would.

`__dir__`, `__FILE__ == $0`, and every path Ruby builds from them hold as under `ruby main.rb`.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
# Wrong: true under `ruby main.rb` only.
puts "usage: main.rb NAME" if $0 == "main.rb"

# Right: the program's own name, wherever it runs.
puts "usage: #{File.basename($0)} NAME" if ARGV.empty?
```
<!-- SPDX-SnippetEnd -->

What to do: compare `__FILE__` with `$0` to tell whether a file is the program, take `File.basename($0)` for its name, and find the project's files from `__dir__`.

### The gems' `.gem` files

RubyGems keeps the `.gem` file that it installed each gem from, in the `cache` folder beside the gems. An app has each gem unpacked and doesn't have that file, whether the gem is yours or came with Ruby. Only a desktop app with [`build-tools`](fledge-kdl.md#build-tools) has the files.

Your program finds each gem, its version, its files, and its license as it does under `ruby main.rb`. It sees a difference in these:

- **`Gem::Specification#cache_file`** returns the path where the file would be, and no file is there.
- **`gem pristine`** downloads the file from RubyGems.org, or from the servers that the person gave RubyGems, and installs the gem again. With no network, or for a gem that none of those servers has, it says `Skipped rainbow-3.1.1, it was not found from cache and remote sources`, leaves the gem as it is, and exits with status 0. For `rdoc` and `nkf`, at the versions that Ruby carries, RubyGems.org has other files than Ruby's, and `gem pristine` installs those.
- **`gem unpack`** downloads the file too, and fails without it. `bundle pristine` doesn't download it, and says that it doesn't exist. `gem check` reports it missing for every gem.
- **Files that only Ruby's `.gem` files have.** Ruby doesn't install every file of a gem that it carries, so some were in the `.gem` file alone, such as the C headers in `ext` of `bigdecimal`, `fiddle`, and `nkf`. An app doesn't have them.
- **Bundler, run on a project with a `vendor/cache`,** can't take a gem's file from your app ([Bundler on a project with a `vendor/cache`](#bundler-on-a-project-with-a-vendorcache)).

What to do: if your program reads a gem's `.gem` file, put the file in your project. Run `fledge bundle cache`, which writes the files to `vendor/cache`, and copy the ones that your program reads to another folder, such as `gem-files`, since [`vendor/cache` doesn't ship](built-app.md#the-projects-files). Then read them from there:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
spec = Gem.loaded_specs["rainbow"]

# Wrong: the app has no file at this path.
file = spec.cache_file

# Right: the copy in your project.
file = File.join(__dir__, "gem-files", File.basename(spec.cache_file))
```
<!-- SPDX-SnippetEnd -->

For `gem pristine` with no network, copy the file to `spec.cache_file` before you run it, in an app whose folder the person can write.

> [!WARNING]
> Don't ship the `.gem` file of a gem that has compiled code in a Mac app that you notarize. Apple looks inside it, and fledge doesn't sign the code in your project's archives ([macOS: notarize](../how-to/signing.md#macos-notarize)).

#### Bundler on a project with a `vendor/cache`

Your program can run Bundler on another project, as an editor or a build tool does. When that project has a `vendor/cache` folder, `bundle install` and `bundle cache` put there the `.gem` file of each gem that the project locks and the folder lacks, and for a gem that your app has, Bundler takes the file from your app. That goes for every gem but a default one, a gem that is part of Ruby's standard library, such as `json` at the version that Ruby carries, whose file no app has. An app without [`build-tools`](fledge-kdl.md#build-tools) has no file to take:

- `bundle install` with an up-to-date `Gemfile.lock` stops with `Missing gem file 'rake-13.4.2.gem'.`, with a network or without one.
- With no network, `bundle cache` stops with `Could not reach host index.rubygems.org.`
- With a network, `bundle cache`, and `bundle install` that has to write `Gemfile.lock` again, download the file into your app's folder. In a folder that the person can't write, they stop with `There was an error while trying to write to` and the file's path. In a signed Mac app that the person can write, the app's signature no longer fits the app.

The `.gem` files aren't all that Bundler writes in your app. It installs gems in your app's folder: each gem that the project needs and your app lacks, and a default gem, which it downloads, or takes from `vendor/cache`, and installs again.

What to do depends on the gems that your app has. When it has every gem that the project locks, run `bundle install` with `--local`, so that Bundler doesn't ask a server, and `--no-cache`, so that it leaves `vendor/cache` as it is. Run it through `Bundler.with_unbundled_env`, which keeps your app's `Gemfile` out of the command:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
require "bundler"

project = ARGV.fetch(0)
Bundler.with_unbundled_env do
  # Wrong: stops with "Missing gem file", or downloads into your app.
  #   system("bundle", "install", chdir: project)

  # Right: writes nothing in your app or in vendor/cache.
  system("bundle", "install", "--local", "--no-cache", chdir: project, exception: true)
end
```
<!-- SPDX-SnippetEnd -->

That works with a network and without one, in a folder that can't be written and in a signed Mac app. It doesn't help when the project needs a gem that your app lacks, or when its `vendor/cache` has a default gem's file: Bundler installs that gem in your app.

For those, and for `bundle cache`, set `BUNDLE_PATH` to a folder outside your app that the person can write. Bundler then installs the project's gems there, and writes nothing in your app. Of your app's gems, it uses only the default ones, so it takes each other gem from the project's `vendor/cache` or downloads it, and compiles each that it takes as source and that has an extension, which needs [a compiler](../how-to/native-gems.md#compile-from-source). Give the same `BUNDLE_PATH` to every later command, such as `bundle exec`.

With a network, run `bundle install` and `bundle cache` without `--local`, so that Bundler downloads what it needs. Without one, the project's `vendor/cache` has to have the files already: every gem's for `bundle cache`, and all but the default gems' for `bundle install --local`. `bundle cache` also needs an up-to-date `Gemfile.lock`, which `bundle install --local` writes. Your app can bring the files, as it does [for a program that reads one](#the-gems-gem-files), and copy in those that the project lacks. This program does that for a computer with no network:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
require "bundler"
require "fileutils"

project = ARGV.fetch(0)
files = File.join(__dir__, "gem-files")
cache = File.join(project, "vendor", "cache")
Dir.glob("*.gem", base: files) do |name|
  FileUtils.cp(File.join(files, name), cache) unless File.exist?(File.join(cache, name))
end

env = { "BUNDLE_PATH" => File.join(Dir.home, ".greet", "gems") }
Bundler.with_unbundled_env do
  system(env, "bundle", "install", "--local", chdir: project, exception: true)
  system(env, "bundle", "cache", chdir: project, exception: true)
end
```
<!-- SPDX-SnippetEnd -->

## Every desktop

### The person's Ruby settings

The launcher sets aside, before Ruby starts, every environment variable whose name starts with `RUBY`, `GEM_`, `BUNDLE_`, or `BUNDLER_`, and `GEMRC` and `RI_FORCE_PATH_FOR_DLL`, on Windows in any case. It gives them back to `ENV` before your program's first line. So these variables are in `ENV`, with the person's values, and every program your app starts receives them, but none of them changed how the app's Ruby, RubyGems, or Bundler started:

- `RUBYOPT` and `RUBYLIB` add no option, library, or folder. With `RUBYOPT=-W0`, `ruby main.rb` sets `$VERBOSE` to `nil`, and the app leaves it `false`.
- What Ruby reads only as it boots, such as `RUBY_YJIT_ENABLE`, `RUBY_GC_HEAP_GROWTH_FACTOR`, and `RUBY_THREAD_VM_STACK_SIZE`, has no effect.
- `GEM_HOME`, `GEM_PATH`, and the person's `BUNDLE_` settings change no gem the app loads (see [The gem folders](#the-gem-folders)).

What RubyGems and Bundler read later, after your program starts, reaches them as under `ruby main.rb`.

What to do: set in your code what you'd have set in the environment, such as `RubyVM::YJIT.enable` or `$VERBOSE = nil`. To honor a person's setting, read it from `ENV` yourself. A program your app starts sees the person's settings; to keep it apart from them, start it with those variables set to `nil`, as in `system({"RUBYOPT" => nil}, "ruby", "worker.rb")`.

### The gem folders

`Gem.dir` is the runtime's gem folder, and `Gem.path` holds it alone: never the person's `GEM_HOME` or `GEM_PATH`, nor `Gem.user_dir` (under `~/.gem`, or under `XDG_DATA_HOME`). So a gem the person installed with another Ruby never shadows one of the app's. `gem install` run from the app installs into the runtime's gem folder.

In an app with a `Gemfile`, the gems' entries in `$LOAD_PATH` and `$LOADED_FEATURES`, and the values Bundler puts in `ENV` (`GEM_HOME`, the bundle's folder at the front of `PATH`, `BUNDLE_BIN_PATH`, `BUNDLER_SETUP`, `RUBYLIB`, and `RUBYOPT`), hold paths in the runtime's gem folder, where under `bundle exec` they hold paths in your `GEM_HOME`. The same gems load, in the same order, from each.

What to do: find a gem's files with `Gem.loaded_specs["rainbow"].full_gem_path` or `Gem::Specification.find_by_name`, never by building a path from `GEM_HOME`.

### Fledge's RubyGems defaults

Each runtime carries `rubygems/defaults/operating_system.rb`, the file RubyGems loads as it starts so that whoever packages Ruby can change its defaults. Fledge's keeps `Gem.default_path` to the runtime's gem folder. On macOS, Linux, iOS, and Android, `$LOADED_FEATURES` lists it, where it doesn't under the Ruby you run, which ships no such file. On Windows it takes the place of RubyInstaller's file of the same name (see [RubyInstaller's start-up](#rubyinstallers-start-up)).

The file also prepends an anonymous module to the singleton class of `Gem::BUNDLED_GEMS`, and, the first time a bundled gem that `Gemfile.lock` doesn't lock activates (as `binding.irb` activates `irb`), one to `Bundler`'s singleton class. They let that gem activate in the app's frozen bundle as it does under `bundle exec`. Each shows in `ancestors` of the singleton class, and defines no constant.

What to do: nothing, unless your code lists `$LOADED_FEATURES` or a singleton class's `ancestors` and expects an exact match.

### `ruby` and gems' commands on `PATH`

Before your program runs, the launcher puts the folder of the app's `ruby` and its gems' commands first on `PATH`, as your shell has the Ruby you run first. So `system("rake")`, backquotes, `Open3`, `ruby -S rake`, and `system("ruby", "worker.rb")` run the app's, never a Ruby the person happens to have. In an app with a `Gemfile`, Bundler puts the bundle's folder before it, as under `bundle exec`, and `Bundler.original_env`, `with_original_env`, and `with_unbundled_env` give the person's `PATH` with the app's Ruby first. The rest of the person's `PATH` stays, in its order.

What to do: run Ruby and your gems' commands by name, as you would under `ruby main.rb`. Android does the same; iOS starts no program (see [On iOS](#on-ios)).

### Symbolic links in a wheel or an npm package

A wheel or an npm package that [`packages`](fledge-kdl.md#packages) asks for holds no symbolic link, since pip writes each entry of a wheel as a file, and npm drops each link as it unpacks a package. A link of the project or of a gem is a copy of what it leads to, so `File.symlink?` returns `false` for it, and writing to one copy leaves the other as it was. On Linux, Ruby's library is at `lib/libruby.so.4.1` alone: `RbConfig::CONFIG["LIBRUBY_SO"]` returns `libruby.so.4.1.0`, a file that isn't there, and `lib/libruby.so` is a linker script. The app from the archive keeps its links.

What to do: to open Ruby's library, use the file `libruby.so.4.1` in `RbConfig::CONFIG["libdir"]`, the name the library gives itself.

### A Ruby started on the app's program

The runtime's `ruby`, whose path `RbConfig.ruby` returns, hands a script that is one of the app's programs to that program's launcher. So `exec RbConfig.ruby, $0, *ARGV` restarts the app as it first started, with the person's Ruby settings set aside again and the app's gems set up again, where plain `ruby` would boot with the person's `RUBYOPT` and without Bundler. The hand-off happens only when the program's path comes first: with an option before it, as in `system(RbConfig.ruby, "--yjit", $0)`, or with any other script, the runtime's `ruby` runs as plain `ruby` does, with the person's settings.

On Windows, as under `ruby.exe`, the restarted app is a new process with a new `Process.pid`, and a windowed app restarted this way opens a console while it runs, since `ruby.exe` is a console program.

What to do: restart with `exec RbConfig.ruby, $0, *ARGV`. To start Ruby with an option, turn the option on in your code instead, as `RubyVM::YJIT.enable` does for `--yjit`.

### bootsnap and msgpack

Some builds of Ruby install two gems a standard Ruby 4.1 doesn't, bootsnap and msgpack, and Fledge's runtimes have neither. If the Ruby you run is one of those builds (jdx/ruby's, or rv-ruby's), `require "bootsnap"` and `require "msgpack"` succeed under `ruby main.rb` without a `Gemfile` and raise `LoadError` in the app.

What to do: add the gem to the `Gemfile` when your program needs it, as you would for any Ruby.

## Apps with a Gemfile

### Bundler's settings

fledge writes the app's `.bundle/config`, which sets `frozen`, `path.system`, `auto_install` off, and the groups the app gets and leaves out. The launcher has Bundler set up the gems frozen, so Bundler never writes `Gemfile.lock`, even in a folder the person can't write, and then makes Bundler's settings again without `frozen`. So your program finds `Bundler.frozen_bundle?` and `Bundler.settings[:frozen]` as `bundle exec` gives them in a project with no such setting. Two things differ:

- After `Bundler.reset!`, or in a Ruby the app starts that requires `bundler/setup`, Bundler reads the app's `.bundle/config` again, and the bundle is frozen.
- `bundler/feature_flag.rb` never loads, since `path.system` answers the question `bundle exec` asks the feature flags, so `$LOADED_FEATURES` lacks it.

The person's `~/.bundle/config`, and their `BUNDLE_` variables, never change which groups or gems the app sets up.

What to do: don't change the bundle at run time. `Bundler.definition.lock` tries to write `Gemfile.lock`, as under `bundle exec`, and raises `Bundler::PermissionError` in a folder the person can't write.

### Gem groups

The app gets the gems of the `Gemfile`'s default group, and of the groups Bundler's settings ask for ([Which gems ship](../how-to/gem-sources.md#which-gems-ship)). `bundle exec` on your computer also sets up `development`, `test`, and every other group, so a `require` of a gem of one raises `LoadError` in the app, and `Bundler.settings[:without]` lists the groups left out.

What to do: move a gem your program requires into the default group, or list its group in Bundler's `with` setting.

### What a gem's build writes for itself

A gem that fledge compiles has no `Makefile`, `mkmf.log`, `gem_make.out`, `config.log`, `config.status`, object file (`.o`), static archive (`.a`), or `.dSYM` folder of debug symbols that the build wrote. The installed gem on your computer, which your program loads under `bundle exec`, has these files, the `Makefile` at least. Many of them hold folders of the computer that built the gem. A file with one of these names that the gem itself holds ships, and so does the rest of what the build wrote, such as data an `extconf.rb` generates, but for what Cargo compiled to run during the build: the procedural macros and build scripts of a Rust gem's crates. For macOS and iOS, and for Windows on another computer, fledge writes underscores over the paths of your home folder, your project, and the build's temporary folder in each file the build wrote: where a file on your computer has `/Users/you/.cargo`, the app's has `/_________/.cargo`. The app has no `build_info` file either, so `Gem::Specification#build_args` returns `[]` for a gem you built with options.

What to do: if your program reads one of these files, have the gem's `extconf.rb` write what it needs under another name. If a gem's Ruby opens a file by a path its build recorded, have it find the file from `__dir__`, since the recorded path leads nowhere on another computer.

### The gemspec

A gemspec in your project ships evaluated, as Bundler ships a git gem's, so a gemspec that lists its files with `git ls-files` needs no git where the app runs. Before your program's first line, Bundler loads each file of your project that the gemspec required or loaded when `fledge build` evaluated it, such as `lib/greet/version.rb`, as `bundle exec` does. Nothing else the code in the gemspec does happens in the app:

- a constant it defines in the `.gemspec` file itself;
- a change it makes to `$LOAD_PATH`, `ENV`, or a global variable;
- code it evaluates from a string;
- a file outside your project that it loads.

What to do: put what your program needs in a file the gemspec requires, as the gemspec that `bundle gem` writes requires `version.rb`.

## Windows

A windowed app on Windows 11 can lose a console program that it starts, as your program does under `rubyw.exe`: see [Console programs on Windows 11](../how-to/windowed-app.md#console-programs-on-windows-11).

### Bundler's variables spelled otherwise

Windows ignores case in a variable's name, so a person may spell Bundler's `BUNDLE_GEMFILE` as `bundle_gemfile`. `bundle exec` keeps their spelling in `ENV` and in `Bundler.original_env`. In an app with a `Gemfile`:

- `ENV` spells it `BUNDLE_GEMFILE`, naming the app's `Gemfile`, and so does the environment of every program the app starts;
- `Bundler.original_env` and `Bundler.unbundled_env` hold no `bundle_gemfile`, before a restart or after it.

Bundler reads its settings by Bundler's spelling, so with the person's, a Ruby your app starts with `bundler/setup` would set up whichever `Gemfile` is set in the person's Bundler settings. Every other variable keeps the person's spelling, as under `bundle exec`.

What to do: read a variable with `ENV["BUNDLE_GEMFILE"]`, which ignores case on Windows, rather than look for its name among `ENV.keys`.

### RubyInstaller's start-up

RubyInstaller's `ruby.exe` runs RubyInstaller's start-up as RubyGems loads, and the app runs none of it:

- Windows looks for a DLL that's loaded by name, or that a gem's extension needs, in System32 and the folder of the app's Ruby. It doesn't search `PATH`, even when your program or a gem adds a folder to it. Under `ruby main.rb`, it searches `PATH` unless the Ruby is RubyInstaller's. RubyInstaller's start-up also adds each folder of `RUBY_DLL_PATH`, and the `bin` folder of an MSYS2 it finds; the app adds neither.
- RubyGems writes nothing into the app's gem folder, sets no `GEM_HOME`, and creates no `%ProgramData%\gemrc`.

What to do: carry in the app every DLL your program loads, and load one with Fiddle or ffi by its absolute path. When a gem doesn't load the DLLs that its extension needs, load them that way before you require the gem ([The DLLs that a gem's extension needs](../how-to/native-gems.md#windows-the-dlls-that-a-gems-extension-needs)).

### Ruby built from source on Windows

On Windows, the app's Ruby is built from Ruby's source with MinGW, not RubyInstaller's build:

- `RubyInstaller` and `Win32::DllDirectory` are not defined.
- The app has YJIT, off until your program turns it on, and no ZJIT: `RubyVM::ZJIT` isn't defined, and `RbConfig::CONFIG["ZJIT_SUPPORT"]` is `"no"`.
- Ruby does Integer arithmetic without GMP, so `Integer::GMP_VERSION` is not defined, except in an app whose project chooses [`opt-in-components`](fledge-kdl.md#opt-in-components), whose Ruby uses GMP.
- After `require "openssl"`, `ENV["SSL_CERT_FILE"]` holds the path of the certificates the runtime contains, unless `SSL_CERT_FILE` or `SSL_CERT_DIR` is set. Every program your app starts afterwards receives it.

What to do: check for `RubyInstaller` with `defined?` before you call it. Turn on YJIT with `RubyVM::YJIT.enable`. Where the same code turns on ZJIT on another platform, write `RubyVM::ZJIT.enable if defined?(RubyVM::ZJIT)`. `fledge build` compiles your gems' extensions against the app's Ruby.

### The AppUserModelID

When `fledge.kdl` has an `identifier`, the launcher gives the process that identifier as its explicit AppUserModelID before your program runs, so that the taskbar groups the app's windows with its shortcut. `ruby.exe` sets none.

What to do: nothing.

## macOS

### Documents opened on macOS

A double-click on a document, a drop on the app's icon, and `open -a APP FILE` start a macOS app with the document's path in an Apple event, not on its command line. When Launch Services starts a windowed app that opens files (see [Open files and folders](../how-to/file-associations.md)), the launcher reads that first event before Ruby starts and puts each path at the end of `ARGV`, after the arguments it was given, as `ruby main.rb ARGS FILE` would have them. A folder is a path like a file's. Each path is spelled as the file system stores it, so a name with accents arrives decomposed.

Your GUI library doesn't receive that first event's documents: AppKit finishes launching and hands its application delegate none of them. A document opened while the app runs reaches the GUI library's event loop as without Fledge, and not `ARGV`.

The launcher waits up to 15 seconds for the event. When none comes, it prints a line on standard error that says so, and starts your program with the arguments it was given.

What to do: read the documents the app was opened with from `ARGV`, on every desktop, and those opened later from your GUI library's events.

## On both phones

These hold on iOS and Android. The first four come from Fledge's phone runtimes; the last two are what each phone's system does to every app.

| What differs | What your code sees | What to do |
| - | - | - |
| The platform | `RUBY_PLATFORM` is `arm64-darwin` on iOS, and `aarch64-linux-android` or `x86_64-linux-android` on Android. `RUBY_DESCRIPTION` ends with it, and the folders of Ruby's platform-specific files in `$LOAD_PATH` and `$LOADED_FEATURES` are named for it. | Compare `RUBY_PLATFORM` with these names to tell a phone from a desktop. |
| Standard output | `$stdout`, a pipe to the system's log, writes each line as it's printed, where `ruby main.rb` buffers a pipe until the buffer fills or the program ends. `$stdout.sync` and `$stdout.tty?` stay `false`, as under `ruby main.rb` with its output to a pipe. | Nothing. A Ruby your Android app starts buffers its pipe as on a desktop. |
| Certificates | After `require "openssl"`, `ENV["SSL_CERT_FILE"]` holds the path of the certificates the runtime contains, `libexec/cert.pem`, unless your program set it or `SSL_CERT_DIR` before. | Nothing: OpenSSL reads them. To trust others, set `SSL_CERT_FILE` before you require `openssl`. |
| The working folder and standard input | `Dir.pwd` is `/`, and `$stdin` is at its end. | Find files from `__dir__`, `Dir.home`, or `Dir.tmpdir`, and take input through the app's interface. |
| The background | The system may stop the app without running its `at_exit` blocks. | Save what matters as you go. |

## On iOS

Apple's [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/#2.5.2), 2.5.2, keep an app to its bundle and its container, and forbid it to download, install, or run code that adds to or changes its features. Apple documents compiling code at run time only for a browser's web content extension ([Protecting code compiled just in time](https://developer.apple.com/documentation/browserenginekit/protecting-code-compiled-just-in-time)).

| What differs | What your code sees | What to do |
| - | - | - |
| `Process.spawn` and `system` | `Process.spawn` raises `Errno::EPERM`, and `system` returns `nil`. | Do the work in the app's process, with a Ruby library or a gem's C extension. |
| `IO.popen` and backquotes | On an iPhone or iPad, they return `""`, raise nothing, and leave `$?` as `#<Process::Status: uninitialized>`, whether or not the program exists. In the Simulator, they run a program that your Mac has, such as `echo`, and return `""` for one that's missing. Your app can't learn from `""` whether a program ran or exists. | Don't start programs with them, and don't rely on what they do in the Simulator. |
| `RbConfig.ruby` | It returns where the runtime's `ruby` would be, and no file is there, since iOS's Ruby is a library inside the app. `exec RbConfig.ruby, $0` fails. | Call `load` or `require` in the same process. |
| The JIT | Ruby is built without YJIT and ZJIT: `RubyVM::YJIT` and `RubyVM::ZJIT` aren't defined, and `RbConfig::CONFIG["YJIT_SUPPORT"]` and `["ZJIT_SUPPORT"]` are `"no"`. | Turn one on only where it's defined: `RubyVM::YJIT.enable if defined?(RubyVM::YJIT)`. |
| The stack limit | The main thread, where Ruby runs, has a 64 MB stack, from a linker flag in Fledge's iOS project, and `Process.setrlimit(:STACK, ...)` raises `Errno::EINVAL`. | Leave the stack limit as it is. |
| The bundle | On a device, the app's bundle can't be written to; in the Simulator it can. | Write under `Dir.home` or `Dir.tmpdir`. |
| Users and groups, in the Simulator | The app runs as your Mac's user, whom the Simulator's user database lacks: `Etc.getpwuid(Process.uid)` raises `ArgumentError`, `Process.groups` raises `Errno::EINVAL`, and `File.grpowned?` is true only for a file of the app's primary group. | Don't look the app's user up with `Etc`. |

## On Android

Android 10 took away an app's permission to run files in its home folder: an app that targets Android 10 or later "cannot invoke `execve()` directly on files within the app's home directory", as Android's [behavior changes for Android 10](https://developer.android.com/about/versions/10/behavior-changes-10#execute-permission) say.

| What differs | What your code sees | What to do |
| - | - | - |
| `HOME` | Android gives an app no `HOME`, so the runtime sets it to the app's files folder: `Dir.home` is a folder the app may write, and a Ruby the app starts inherits it. | Keep the app's files under `Dir.home`. |
| Files the app writes | Running one, such as a script in `Dir.tmpdir`, raises `Errno::EACCES` from `Process.spawn`, and `system` returns `nil`. The system's programs, and the app's `ruby`, run. | Hand the script to the program that reads it: `system("sh", path)` or `system(RbConfig.ruby, path)`. |
| Gems' commands | Each command in the app's `bin` folder is a link to the runtime's `ruby` program, which runs RubyGems' script for it. `system("rake")`, `ruby -S rake`, and `load` work as on a desktop, but `File.read(File.join(Gem.bindir, "rake"))` reads the program's bytes. | Run a command by its name, and read a gem's script from the gem, with `Gem.loaded_specs["rake"].bin_file("rake")`. |
| `exec` | `exec RbConfig.ruby, $0` replaces the app's process, Java and all, and Android ends the app. `system` and `spawn` start Ruby in a separate process without Java. | Start Ruby with `system` or `spawn`. |
| ZJIT | `RubyVM::ZJIT.enabled?` is `false` and `RbConfig::CONFIG["ZJIT_SUPPORT"]` is `"yes"`, where a desktop Ruby built without ZJIT, such as jdx/ruby's, lacks `RubyVM::ZJIT`. YJIT and ZJIT are each off until your program turns one on. | Test with `defined?(RubyVM::ZJIT)` before you turn it on. |
| `/dev` | `Dir.children("/dev")` raises `Errno::EACCES`. | Don't list `/dev`. |
| Time zones | There are no `right/` zones, so `TZ=right/UTC` is UTC, which counts no leap second. | Don't rely on a `right/` zone. |
| The build's tools | `RbConfig::CONFIG["AR"]` and `["STRIP"]` hold the paths of the Android NDK's tools on the computer that built the runtime, which the phone lacks. | Compile extensions on your computer, as fledge does when it writes the project. |
