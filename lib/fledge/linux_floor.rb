# frozen_string_literal: true

module Fledge
  # The oldest Linux that apps on a runtime run on, as PyPA's manylinux
  # policies describe one: by its glibc. Everything Fledge compiles into
  # a Linux runtime is built in the manylinux image of the runtime's
  # floor (<tt>tasks/runtime_builder.rb</tt>), so no file of the runtime
  # needs a newer glibc, and the start code of that glibc is what its
  # programs contain.
  #
  # A floor also says how new a libstdc++ every Linux with that glibc
  # has, and which distribution to build on for apps that run there.
  #
  # Ask a platform for the floor of one of its runtimes
  # (Fledge::Platform#linux_floor), which is the one place that says which
  # runtime has which.
  #
  # === Examples
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   floor = Fledge::Platform.find("x86_64-linux").linux_floor(opt_in: false)
  #   floor.glibc        # => "2.28"
  #   floor.libstdcxx    # => {"GLIBCXX" => "3.4.24", "CXXABI" => "1.3.11"}
  #   floor.distribution # => "AlmaLinux 8"
  #--
  # SPDX-SnippetEnd
  #++
  class LinuxFloor < Data.define(:glibc, :libstdcxx, :distribution, :compiler)
    ##
    # :attr_reader: glibc
    # The oldest glibc the apps run on, such as <tt>"2.28"</tt>.

    ##
    # :attr_reader: libstdcxx
    # The newest libstdc++ symbol version of each family (GLIBCXX,
    # CXXABI) that every Linux with that glibc has: the newest that
    # auditwheel 6.4.2's <tt>manylinux-policy.json</tt> allows a wheel of
    # that glibc's policy, the policies Fledge::Linkage::SYSTEM_LIBRARIES
    # follows. A compiled file that needs a newer one may not load there
    # (Fledge::NativeBuild::Floors).

    ##
    # :attr_reader: distribution
    # A distribution with that glibc, which an app built on it runs as
    # widely as its runtime does.

    ##
    # :attr_reader: compiler
    # The distribution's C++ compiler, whose output needs no newer
    # libstdc++ than the distribution's, as the words that follow "with
    # its" in a sentence.

    # manylinux_2_28's, AlmaLinux 8. openEuler 20.03's libstdc++ 7.3.0
    # has nothing newer than the policy's versions, though Debian 10's
    # 8.3.0 and AlmaLinux 8's 8.5.0 have GLIBCXX_3.4.25.
    MANYLINUX_2_28 = new(glibc: "2.28", libstdcxx: { "GLIBCXX" => "3.4.24", "CXXABI" => "1.3.11" }.freeze, distribution: "AlmaLinux 8",
      compiler: "gcc-toolset compiler, such as gcc-toolset-14-gcc-c++")
  end
end
