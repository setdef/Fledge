# frozen_string_literal: true

require_relative "test_helper"
require "open3"

class RuntimeContentsTest < Minitest::Test
  def test_reads_the_gem_folder_its_gems_and_its_ruby
    Dir.mktmpdir do |dir|
      {
        "x86_64-linux" => "lib/ruby/gems/4.1.0+5",
        "x64-mingw-ucrt" => "ruby/lib/ruby/gems/4.1.0+5",
      }.each do |name, gem_dir|
        contents = Fledge::RuntimeContents.read(FakeRuntime.write(dir, Fledge::Platform.find(name)))

        assert_equal [gem_dir, %w[csv-3.3.5 json-2.18.0 rdoc-7.0.4], "4.1.0"], [contents.gem_dir, contents.gems, contents.ruby_version]
        assert_equal FakeRuntime::ARCH.fetch(name), contents.arch
        assert_equal ["#{gem_dir}/plugins/rdoc_plugin.rb"], contents.plugins
      end
    end
  end

  # A gem's compiled file may need a library the runtime ships, such as
  # Ruby's DLL on Windows or libxcrypt on Linux.
  def test_reads_the_file_names_of_the_shared_libraries_it_ships
    Dir.mktmpdir do |dir|
      extra = [
        Fledge::Entry.file("ruby/bin/x64-ucrt-ruby400.dll", "MZ"),
        Fledge::Entry.file("ruby/bin/libgmp-10.dll", "MZ"),
        Fledge::Entry.file("ruby/bin/ruby.exe", "MZ"),
]
      windows = Fledge::RuntimeContents.read(FakeRuntime.write(dir, Fledge::Platform.find("x64-mingw-ucrt"), extra:))
      linux = Fledge::RuntimeContents.read(FakeRuntime.write(dir, Fledge::Platform.find("x86_64-linux"),
        extra: [Fledge::Entry.file("lib/libcrypt.so.2", "ELF"), Fledge::Entry.file("lib/libfoo.dylib", "")]))

      assert_equal %w[libgmp-10.dll x64-ucrt-ruby400.dll], windows.libraries
      assert_equal %w[libcrypt.so.2 libfoo.dylib], linux.libraries
    end
  end

  # One runtime's contents are one value, whatever order its archive
  # lists its files in.
  def test_the_libraries_come_sorted_whatever_order_the_archive_lists_them_in
    Dir.mktmpdir do |dir|
      rbconfig = "CONFIG[\"MAJOR\"] = \"4\"\nCONFIG[\"MINOR\"] = \"1\"\nCONFIG[\"TEENY\"] = \"0\"\nCONFIG[\"arch\"] = \"x86_64-linux\"\n"
      ruby = [
        Fledge::Entry.file("lib/ruby/gems/4.1.0+5/specifications/a-1.gemspec", ""),
        Fledge::Entry.file("lib/ruby/4.1.0+5/x86_64-linux/rbconfig.rb", rbconfig),
      ]
      libraries = [Fledge::Entry.file("lib/libz.so.1", "ELF"), Fledge::Entry.file("lib/libcrypt.so.2", "ELF")]

      found = [libraries, libraries.reverse].map.with_index do |order, index|
        Fledge::RuntimeContents.read(packed_in_order(File.join(dir, "runtime-#{index}.tar.gz"), ruby + order)).libraries
      end

      assert_equal [%w[libcrypt.so.2 libz.so.1]] * 2, found
    end
  end

  # RubyGems keeps a gem's compiled extensions in a folder named for the
  # Ruby's ABI, with -static for a Ruby without a shared library, as the
  # iOS runtime's is (Gem.extension_api_version).
  def test_reads_the_folder_name_rubygems_gives_a_gems_extensions
    Dir.mktmpdir do |dir|
      rbconfig = "CONFIG[\"MAJOR\"] = \"4\"\nCONFIG[\"MINOR\"] = \"1\"\nCONFIG[\"TEENY\"] = \"0\"\nCONFIG[\"arch\"] = \"x86_64-linux-android\"\n"
      apis = %w[yes no].to_h do |shared|
        archive = File.join(dir, "#{shared}.tar.gz")
        FakeRuntime.pack(archive, "top", [
          Fledge::Entry.file("lib/ruby/gems/4.1.0+5/specifications/a-1.gemspec", ""),
          Fledge::Entry.file("lib/ruby/4.1.0+5/x86_64-linux-android/rbconfig.rb", "#{rbconfig}CONFIG[\"ENABLE_SHARED\"] = \"#{shared}\"\n"),
        ])
        [shared, Fledge::RuntimeContents.read(archive).extension_api]
      end

      assert_equal({ "yes" => "4.1.0+5", "no" => "4.1.0+5-static" }, apis)
    end
  end

  # Windows finds a DLL an extension imports by name only in the folder
  # the app's Ruby searches, its bin folder, or among what is loaded,
  # Ruby's DLL first; a DLL anywhere else in the runtime, such as the
  # libffi-8.dll beside fiddle.so or a libz-1.dll in Ruby's architecture
  # folder, is no other extension's (probed on Windows 11 with a Ruby
  # Fledge built: an extension whose DLL was in the architecture folder,
  # or beside it, failed to load with error 126, and found it in a
  # folder the launcher had added).
  def test_on_windows_only_the_dlls_where_the_apps_ruby_searches_are_counted
    Dir.mktmpdir do |dir|
      gems = "ruby/lib/ruby/gems/4.1.0+5"
      extra = [
        Fledge::Entry.file("ruby/bin/x64-ucrt-ruby410.dll", "MZ"),
        Fledge::Entry.file("ruby/bin/libgmp-10.dll", "MZ"),
        Fledge::Entry.file("ruby/lib/ruby/4.1.0+5/fake-arch/libz-1.dll", "MZ"),
        Fledge::Entry.file("#{gems}/extensions/x64-mingw-ucrt/4.1.0+5/fiddle-1.1.8/libffi-8.dll", "MZ"),
        Fledge::Entry.file("ruby/lib/ruby/4.1.0+5/lib/engines-3/capi.dll", "MZ"),
        Fledge::Entry.file("tools/nsis/Plugins/System.dll", "MZ"),
      ]
      windows = Fledge::RuntimeContents.read(FakeRuntime.write(dir, Fledge::Platform.find("x64-mingw-ucrt"), extra:))

      assert_equal %w[libgmp-10.dll x64-ucrt-ruby410.dll], windows.libraries
    end
  end

  # An rbconfig.rb, a specification, and a plugin are Ruby's only where
  # Ruby keeps them: a backup beside one, and a folder whose name merely
  # ends in lib, hold none. The archive lists these first, so that a
  # reader that took one for Ruby's would take it in place of the real one.
  def test_reads_no_file_whose_path_only_resembles_rubys
    Dir.mktmpdir do |dir|
      rbconfig = -> (arch) { "CONFIG[\"MAJOR\"] = \"4\"\nCONFIG[\"MINOR\"] = \"1\"\nCONFIG[\"TEENY\"] = \"0\"\nCONFIG[\"arch\"] = \"#{arch}\"\n" }
      entries = [
        Fledge::Entry.file("lib/ruby/4.1.0+5/x86_64-linux/rbconfig.rb.orig", rbconfig.call("backup")),
        Fledge::Entry.file("vendor/mylib/ruby/4.1.0+5/x86_64-linux/rbconfig.rb", rbconfig.call("vendored")),
        Fledge::Entry.file("lib/ruby/gems/4.1.0+5/specifications/b-1.gemspec.orig", ""),
        Fledge::Entry.file("vendor/mylib/ruby/gems/4.1.0+5/specifications/c-1.gemspec", ""),
        Fledge::Entry.file("vendor/mylib/ruby/gems/4.1.0+5/plugins/c_plugin.rb", ""),
        Fledge::Entry.file("lib/ruby/gems/4.1.0+5/specifications/a-1.gemspec", ""),
        Fledge::Entry.file("lib/ruby/4.1.0+5/x86_64-linux/rbconfig.rb", rbconfig.call("x86_64-linux")),
      ]

      contents = Fledge::RuntimeContents.read(packed_in_order(File.join(dir, "runtime.tar.gz"), entries))

      assert_equal ["lib/ruby/gems/4.1.0+5", ["a-1"], [], "x86_64-linux"], [contents.gem_dir, contents.gems, contents.plugins, contents.arch]
    end
  end

  def test_an_archive_that_is_not_a_runtime_is_refused
    Dir.mktmpdir do |dir|
      bare = File.join(dir, "bare.tar.gz")
      FakeRuntime.pack(bare, "top", [Fledge::Entry.file("lib/ruby/gems/4.0.0/specifications/a-1.gemspec", "")])
      error = assert_raises(Fledge::Error) { Fledge::RuntimeContents.read(bare) }
      assert_equal "#{bare} is not a Fledge runtime: it holds no rbconfig.rb", error.message

      archless = File.join(dir, "archless.tar.gz")
      FakeRuntime.pack(archless, "top", [
        Fledge::Entry.file("lib/ruby/gems/4.0.0/specifications/a-1.gemspec", ""),
        Fledge::Entry.file("lib/ruby/4.0.0/x/rbconfig.rb", "CONFIG[\"MAJOR\"] = \"4\"\nCONFIG[\"MINOR\"] = \"0\"\nCONFIG[\"TEENY\"] = \"9\"\n"),
      ])
      error = assert_raises(Fledge::Error) { Fledge::RuntimeContents.read(archless) }
      assert_equal "#{archless} is not a Fledge runtime: its rbconfig.rb names no arch", error.message

      empty = File.join(dir, "empty.tar.gz")
      FakeRuntime.pack(empty, "top", [])
      error = assert_raises(Fledge::Error) { Fledge::RuntimeContents.read(empty) }
      assert_equal "#{empty} is not a Fledge runtime: it holds no one gem folder ()", error.message
    end
  end

  def test_reads_the_runtimes_software_bill_of_materials
    Dir.mktmpdir do |dir|
      linux = Fledge::Platform.find("x86_64-linux")
      runtime = FakeRuntime.write(dir, linux, extra: [FakeRuntime.sbom("libxcrypt, which backs String#crypt" => "LGPL-2.1-or-later")])
      assert_equal ["libxcrypt (LGPL-2.1-or-later)"], Fledge::RuntimeContents.read(runtime).sbom.opt_in_only.map(&:to_s)

      bare = FakeRuntime.pack(File.join(dir, "bare.tar.gz"), "top", FakeRuntime.ruby("lib/ruby", linux))
      error = assert_raises(Fledge::Error) { Fledge::RuntimeContents.read(bare).sbom }
      assert_equal "#{bare} is not a Fledge runtime: it holds no notices/sbom.spdx.json", error.message
    end
  end

  # A runtime on Outfit's ruby keeps Outfit's bill of materials for that
  # ruby, which the runtime's refers to.
  def test_reads_the_bill_of_materials_the_runtimes_refers_to
    Dir.mktmpdir do |dir|
      bills = [FakeRuntime.sbom_beside_outfits("libfuse, which mounts" => "LGPL-2.1-only"), FakeRuntime.outfit_sbom("libxcrypt, which backs" => "LGPL-2.1-or-later")]
      runtime = FakeRuntime.write(dir, Fledge::Platform.find("x86_64-linux"), extra: bills)

      assert_equal ["libfuse (LGPL-2.1-only)", "libxcrypt (LGPL-2.1-or-later)"], Fledge::RuntimeContents.read(runtime).sbom.opt_in_only.map(&:to_s)
    end
  end

  def test_reads_one_slice_of_an_ios_runtime
    Dir.mktmpdir do |dir|
      runtime = FakeRuntime.write_mobile(dir, Fledge::MobilePlatform.find("ios"))

      contents = Fledge::RuntimeContents.read(runtime, under: "OutfittedRuby.xcframework/ios-arm64/")

      assert_equal ["lib/ruby/gems/4.1.0+5", ["csv-3.3.5", "json-2.18.0", "rdoc-7.0.4"], "4.1.0", "arm64-darwin"],
        [contents.gem_dir, contents.gems, contents.ruby_version, contents.arch]
      error = assert_raises(Fledge::Error) { Fledge::RuntimeContents.read(runtime) }
      assert_match(/holds no one gem folder/, error.message, "two slices are two Rubies")
    end
  end

  # Packs +entries+ under the folder top into the archive +path+, in the
  # order given, and answers +path+. Given a folder, tar packs its files
  # in the order the file system lists them, and on two computers' ext4
  # disks Linux listed RUBY_DESCRIPTION first on one and last on the
  # other: code that took the last file for the description passed where
  # it came last. tar packs the paths it is given in their order, on
  # every computer.
  def packed_in_order(path, entries)
    Dir.mktmpdir do |stage|
      top = File.join(stage, "top")
      entries.each { |entry| entry.write_into(top) }
      paths = entries.map { |entry| File.join("top", entry.path) }
      out, status = Open3.capture2e(Fledge::Archive.tar, "-czf", path, "-C", stage, *paths)
      assert_predicate status, :success?, out
    end
    path
  end

  # RubyGems and Bundler compare a gem's required_ruby_version and a
  # Gemfile's ruby with Gem.ruby_version, which for a preview or a
  # development build of Ruby (PATCHLEVEL -1) adds the name
  # RUBY_DESCRIPTION gives it after RUBY_VERSION. rbconfig.rb records no
  # such name, so the runtime's RUBY_DESCRIPTION file, written when the
  # runtime is built, gives it, beside the Ruby of an iOS slice too.
  def test_a_preview_or_development_rubys_version_is_the_one_rubygems_reports
    Dir.mktmpdir do |dir|
      read = lambda do |patchlevel, description, under: ""|
        rbconfig = "CONFIG[\"MAJOR\"] = \"4\"\nCONFIG[\"MINOR\"] = \"1\"\nCONFIG[\"TEENY\"] = \"0\"\n" \
          "CONFIG[\"PATCHLEVEL\"] = \"#{patchlevel}\"\nCONFIG[\"arch\"] = \"x86_64-linux\"\n"
        entries = [
          *(description ? [Fledge::Entry.file("RUBY_DESCRIPTION", "#{description}\n")] : []),
          Fledge::Entry.file("#{under}lib/ruby/gems/4.1.0+5/specifications/a-1.gemspec", ""),
          Fledge::Entry.file("#{under}lib/ruby/4.1.0+5/x86_64-linux/rbconfig.rb", rbconfig),
        ]
        Fledge::RuntimeContents.read(packed_in_order(File.join(dir, "runtime-#{entries.hash}.tar.gz"), entries), under:)
      end

      assert_equal "4.1.0.preview1", read.call("-1", "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f)").ruby_version
      assert_equal "4.1.0.dev", read.call("-1", "ruby 4.1.0dev (2026-11-10 master 0e25874222)").ruby_version
      assert_equal "4.1.0.preview1",
        read.call("-1", "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f)", under: "OutfittedRuby.xcframework/ios-arm64/").ruby_version
      release = read.call("0", "ruby 4.1.0p0 (2026-12-25 revision 0123456789)")
      assert_equal "4.1.0", release.ruby_version, "a release's version is RUBY_VERSION"
      assert_equal "4.1.0", read.call("-1", nil).ruby_version, "a runtime that records no description"
      assert_equal ["0", "-1"], [release.patchlevel, read.call("-1", nil).patchlevel], "RUBY_PATCHLEVEL, which Bundler compares too"
    end
  end
end
