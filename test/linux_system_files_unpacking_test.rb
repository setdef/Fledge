# frozen_string_literal: true

require_relative "test_helper"
require "fledge/linux_system_files"
require "rubygems/package"

# Fledge::LinuxSystemFiles::Unpacking, which writes the same files on every
# computer, given a tar like one of a Debian package.
class LinuxSystemFilesUnpackingTest < Minitest::Test
  LIBRARIES = "usr/lib/x86_64-linux-gnu"
  GCC = "usr/lib/gcc/x86_64-linux-gnu/8"

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @source = Fledge::LinuxSystemFiles::Debian.new("x86_64-linux-gnu", nil)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # Unpacks a tar for each of +tars+, whose +files+ are by path and whose
  # +links+ lead from a path to another, and returns the paths written.
  def unpack(*tars)
    unpacking = Fledge::LinuxSystemFiles::Unpacking.new(@dir, @source)
    tars.each { |tar| unpacking.add(tar_of(**tar), "a.deb") }
    unpacking.finish
    Dir.glob("**/*", base: @dir).select { |path| File.file?(File.join(@dir, path)) }.sort
  end

  def tar_of(files: {}, links: {})
    io = StringIO.new("".b)
    Gem::Package::TarWriter.new(io) do |tar|
      files.each { |path, text| tar.add_file_simple("./#{path}", 0o644, text.bytesize) { |file| file.write(text) } }
      links.each { |path, target| tar.add_symlink("./#{path}", target, 0o777) }
    end
    io.rewind
    io
  end

  def read(path)
    File.read(File.join(@dir, path))
  end

  # A link in one package may lead to a file of another, from the top of the
  # system, and by way of a second link.
  def test_each_link_is_a_copy_of_the_file_it_leads_to
    written = unpack({ links: { "#{LIBRARIES}/libdl.so" => "/lib/x86_64-linux-gnu/libdl.so.2", "#{GCC}/libstdc++.so" => "../../../x86_64-linux-gnu/libstdc++.so.6" } },
      {
files: { "lib/x86_64-linux-gnu/libdl-2.28.so" => "dl", "#{LIBRARIES}/libstdc++.so.6" => "cxx" },
links: { "lib/x86_64-linux-gnu/libdl.so.2" => "libdl-2.28.so" },
})

    assert_equal %w[dl cxx], [read("#{LIBRARIES}/libdl.so"), read("#{GCC}/libstdc++.so")]
    refute(written.any? { |path| File.symlink?(File.join(@dir, path)) })
  end

  # libgcc-8-dev links to libraries of packages that nothing here needs, and
  # a link may lead to itself.
  def test_a_link_that_leads_to_no_file_is_left_out
    assert_empty unpack({ links: { "#{GCC}/libasan.so" => "../../../x86_64-linux-gnu/libasan.so.5", "lib/a.so" => "b.so", "lib/b.so" => "a.so" } })
  end

  # Most disks of macOS and Windows would keep one of the two, and every
  # computer has to have the same files.
  def test_two_files_whose_names_differ_only_by_case_are_left_out
    folder = "usr/include/linux/netfilter"

    assert_equal ["#{folder}/x_tables.h"], unpack({ files: { "#{folder}/xt_MARK.h" => "1", "#{folder}/x_tables.h" => "", "#{folder}/xt_mark.h" => "2" } })
  end

  # Clang takes headers such as stddef.h from its own folder.
  def test_what_neither_a_compiler_nor_a_linker_reads_is_left_out
    kept = %w[usr/include/stdio.h usr/include/c++/8/vector]
    left = ["usr/share/doc/libc6/copyright", "etc/ld.so.conf", "#{GCC}/include/stddef.h", "usr/bin/gencat"]

    assert_equal kept.sort, unpack({ files: [*kept, *left].to_h { |path| [path, ""] } })
  end

  # glibc's own static libraries and GCC's libquadmath are under the LGPL,
  # with no exception for what links them.
  def test_no_static_library_is_there_whose_license_an_app_could_not_meet
    kept = ["#{GCC}/libgcc.a", "#{GCC}/libstdc++.a", "#{LIBRARIES}/crti.o", "#{LIBRARIES}/libc_nonshared.a"]
    left = ["#{GCC}/libquadmath.a", "#{LIBRARIES}/libc.a", "#{LIBRARIES}/libm-2.28.a", "#{LIBRARIES}/libmvec_nonshared.a", "#{LIBRARIES}/gcrt1.o"]

    assert_equal kept.sort, unpack({ files: [*kept, *left].to_h { |path| [path, ""] } })
  end

  # Before 2.37, glibc's start code for ARM64 has no such exception, and
  # x86-64's has.
  def test_arm64s_start_files_are_left_out
    left = %w[crt1.o Scrt1.o].map { |name| "usr/lib/aarch64-linux-gnu/#{name}" }
    kept = ["usr/lib/aarch64-linux-gnu/crti.o", "#{LIBRARIES}/Scrt1.o", "#{LIBRARIES}/crt1.o"]

    assert_equal kept.sort, unpack({ files: [*kept, *left].to_h { |path| [path, ""] } })
  end

  # Clang takes libgcc and libstdc++ from the folder of one GCC.
  def test_arm64s_newer_libgcc_goes_beside_its_libstdcxx
    unpack({ files: { "usr/lib/gcc/aarch64-linux-gnu/10/libgcc.a" => "10" }, links: { "usr/lib/gcc/aarch64-linux-gnu/10/libgcc_s.so" => "/lib/libgcc_s.so.1" } },
      { files: { "usr/lib/gcc/aarch64-linux-gnu/8/libstdc++.a" => "8", "lib/libgcc_s.so.1" => "s" } })

    assert_equal %w[libgcc.a libgcc_s.so libstdc++.a], Dir.children(File.join(@dir, "usr/lib/gcc/aarch64-linux-gnu/8")).sort
    refute_path_exists File.join(@dir, "usr/lib/gcc/aarch64-linux-gnu/10")
  end

  # x86-64's libm.so is a text that names libmvec_nonshared.a.
  def test_the_math_library_is_the_shared_one_alone
    unpack({
files: { "#{LIBRARIES}/libm.so" => "GROUP ( libm.so.6 AS_NEEDED ( libmvec_nonshared.a ) )", "lib/x86_64-linux-gnu/libm-2.28.so" => "m" },
links: { "lib/x86_64-linux-gnu/libm.so.6" => "libm-2.28.so" },
})

    assert_equal "m", read("#{LIBRARIES}/libm.so")
  end

  # A Linux with musl need not have GCC's shared libraries, so a link has to
  # find the static ones alone. libquadmath is under the LGPL.
  def test_a_link_for_musl_finds_musl_and_gccs_static_libraries
    @source = Fledge::LinuxSystemFiles::Musl.new("x86_64-linux-musl", nil)
    gcc = "lib/gcc/x86_64-linux-musl/11.3.0"
    top = "x86_64-linux-musl"
    kept = [
      "#{gcc}/crtbeginS.o",
      "#{gcc}/libgcc.a",
      "#{top}/include/c++/11.3.0/vector",
      "#{top}/include/stdio.h",
      "#{top}/lib/Scrt1.o",
      "#{top}/lib/libc.a",
      "#{top}/lib/libc.so",
      "#{top}/lib/libm.a",
      "#{top}/lib/libstdc++.a",
    ]
    left = [
      "#{gcc}/include/stddef.h",
      "#{gcc}/libgcov.a",
      "#{top}/bin/ld",
      "#{top}/lib/ldscripts/elf_x86_64.x",
      "#{top}/lib/libgcc_s.so.1",
      "#{top}/lib/libquadmath.a",
      "#{top}/lib/libstdc++.so.6.0.29",
      "bin/x86_64-linux-musl-gcc",
      "libexec/gcc/x86_64-linux-musl/11.3.0/cc1",
    ]

    written = unpack({ files: [*kept, *left].to_h { |path| [path, ""] }, links: { "#{top}/lib/libstdc++.so" => "libstdc++.so.6.0.29" } })

    assert_equal kept.sort, written
  end

  def test_a_file_that_would_be_written_outside_the_folder_is_refused
    error = assert_raises(Fledge::Error) { unpack({ files: { "lib/../../escaped.h" => "" } }) }

    assert_equal "a.deb holds lib/../../escaped.h, which is not a safe path", error.message
  end

  # ADR 111: what a link takes from the system's files is Fledge's choice, so
  # an app that hasn't opted in may hold it.
  def test_what_a_link_puts_into_an_extension_is_under_licenses_any_app_may_hold
    licenses = {
      "GCC's start files, libgcc, libatomic, and libstdc++" => "GPL-3.0-or-later WITH GCC-exception-3.1",
      "glibc's crti.o, crtn.o, and libc_nonshared.a, and x86-64's crt1.o" => "LGPL-2.1-or-later WITH GCC-exception-2.0-note",
      "musl" => "MIT",
    }

    assert_equal [:both], licenses.values.map { |license| Fledge::LicensePolicy.ruling(license) }.uniq
  end
end
