# Include the notices of your app's gems

An app holds its gems, in whatever form you hand it out: an archive, an installer, a package, or a phone's app. Their licenses are yours to read and comply with, and many ask you to pass on a copyright notice and the license's text. In this guide, you find what an app's gems contain, and add the notices that are missing. What fledge adds to the app has its notices already, in the app's `notices` folder ([What ships inside an app](../reference/licensing.md)).

This guide shows where to look, and isn't legal advice. Its examples are of a console app, `alibi`, whose `Gemfile` has `rainbow`, `commonmarker`, and `sqlite3`, and `rake` for development.

## List the licenses

Install the project's gems into fledge's cache, and list the license that each one declares:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge bundle install
$ fledge bundle licenses
rainbow: MIT
commonmarker: MIT
rb_sys: MIT
rake-compiler-dock: MIT
bundler: MIT
rake: MIT
sqlite3: BSD-3-Clause
```
<!-- SPDX-SnippetEnd -->

The list also has the gems of groups that the app leaves out, such as `development` ([Which gems ship](gem-sources.md#which-gems-ship)).

## See what ships already

Each gem ships whole, with its license files. List them in an app that you built, here on a Mac:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build
$ ls -d dist/alibi-arm64-darwin/lib/ruby/gems/*/gems/*/LICENSE*
```
<!-- SPDX-SnippetEnd -->

The runtime's gems are in the same folder, and in the list. When a gem of yours isn't in the list, look in its folder for another name, such as `COPYING` or a section of its `README.md`. If it has none, take the text from where the gem's source is published.

## Find what a gem compiles in

A gem's compiled extension can contain libraries that other people wrote, under other licenses. `bundle licenses` doesn't list them, and the gem's license file is often the gem's alone.

- **A gem with a C library in it** may say so in a file: Nokogiri lists its libraries, with their licenses, in `LICENSE-DEPENDENCIES.md`, which ships with the gem. For a gem with no such file, look in its README and its `extconf.rb` for the libraries that it downloads or compiles.
- **A gem written in Rust** contains every crate that it uses. With Rust installed, list them from the folder that has the extension's `Cargo.toml`:

  <!-- SPDX-SnippetBegin -->
  <!--
    SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
    SPDX-License-Identifier: MIT-0
  -->
  ```console
  $ cd "$(fledge bundle show commonmarker)/ext/commonmarker"
  $ cargo tree --target all --edges normal,no-proc-macro --prefix none --format "{p}: {l}" | sort -u
  adler2 v2.0.1: 0BSD OR MIT OR Apache-2.0
  aho-corasick v1.1.4: Unlicense OR MIT
  base64 v0.22.1: MIT OR Apache-2.0
  ...
  ```
  <!-- SPDX-SnippetEnd -->

  [cargo-about](https://github.com/EmbarkStudios/cargo-about) writes the crates' license texts into one file. The extension also contains Rust's standard library, whose notices are in `share/doc/rust` in the folder that `rustc --print sysroot` prints.

A compiler can put a library in an extension too. [What a build adds outside the runtime](../reference/licensing.md#on-every-platform) lists what GCC and the Android NDK add.

## Put the notices in the project

1. Write the notices that are missing into a file at the top of the project, such as `THIRD-PARTY-NOTICES.txt`, and commit it. The app gets it with the rest of the project, on every platform.
2. Build the app, and check that the file is in it:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```console
   $ fledge build
   $ tar -tzf dist/alibi-arm64-darwin.tar.gz | grep THIRD-PARTY
   alibi-arm64-darwin/app/THIRD-PARTY-NOTICES.txt
   ```
   <!-- SPDX-SnippetEnd -->

3. If a license asks you to show its notice to the people who use the app, have your program show the file, such as for an option `--licenses`:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```ruby
   puts File.read(File.join(__dir__, "THIRD-PARTY-NOTICES.txt")) if ARGV.include?("--licenses")
   ```
   <!-- SPDX-SnippetEnd -->

Go through the guide again when `Gemfile.lock` changes: a new version of a gem can contain other libraries.
