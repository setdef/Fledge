# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

# Fledge's RubyGems defaults for a built app.
#
# RubyGems loads rubygems/defaults/operating_system.rb, when one exists,
# so that whoever packages Ruby can change its defaults (rubygems.rb
# lines 59 to 60 and 1464 to 1476 at Ruby 4.1.0-preview1). Debian and
# RubyInstaller ship one; rv-ruby does not.
#
# Left alone, Gem.default_path puts Gem.user_dir (~/.gem/ruby/4.1.0+5, or
# ~/.local/share/gem/ruby/4.1.0+5) first whenever the person's home folder
# exists (rubygems/defaults.rb, Gem.default_path), so a gem they installed
# with their own Ruby 4.1 would shadow a gem the app ships, json
# included. Here the app's gems come from the runtime and nowhere else.
#
# The launcher hides GEM_HOME and GEM_PATH from Ruby's boot, and has
# RubyGems settle its paths before it puts them back, so this
# default is the whole path for the app, while the app's own child
# processes still see the person's variables. It works the same way on
# Windows, where a Fledge runtime ships this file too.
#--
# SPDX-SnippetBegin
# SPDX-License-Identifier: Ruby OR MIT
# SPDX-SnippetCopyrightText: Chad Fowler, Rich Kilmer, Jim Weirich and others
# SPDX-SnippetComment: Gem.default_path, adapted from RubyGems'
#   lib/rubygems/defaults.rb at Ruby v4.1.0-preview1 (2d08b5f42f), keeping
#   only its default_dir, through the operating_system.rb hook RubyGems
#   documents there for packagers.
#++
module Gem
  # The runtime's own gem folder, and nothing else.
  def self.default_path
    [default_dir]
  end
end
#--
# SPDX-SnippetEnd
#++

# On Windows, the app starts as RubyInstaller's start-up starts
# ruby.exe, where RubyInstaller's own operating_system.rb requires its
# library first and then calls
# RubyInstaller::Runtime.enable_dll_search_paths. Gems test for what
# the library defines: mysql2 0.5.6 preloads libmysql.dll by bare name
# unless defined?(RubyInstaller) (lib/mysql2.rb, lines 7 to 30).
# Requiring it only defines modules and autoloads
# (ruby_installer/runtime.rb and runtime/singleton.rb, in the runtime's
# own copy from RubyInstaller's head build of 2026-11-10).
#
# The call adds each folder of RUBY_DLL_PATH to the folders Windows
# searches for a DLL, then, in Msys2Installation#enable_dll_search_paths
# (runtime/msys2_installation.rb, lines 134 to 145), Ruby's archdir,
# "for libcrypto.dll loading zlib.dll and legacy.dll loading
# libcrypto.dll", then MSYS2's bin folder, "for user-installed gems",
# when it finds an MSYS2. Here only the archdir is added, with the same
# DllDirectory.new, so that a gem's extension finds the DLLs the
# runtime keeps there, as under ruby.exe: rugged's, compiled from
# source, imports the libz-1.dll the runtime adds there. The other two
# would let the person's own folders into the app's DLL search, and the launcher
# hides RUBY_DLL_PATH from Ruby's boot (scrub.c). The rest of RubyInstaller's
# file writes into the gem folder, may set GEM_HOME, and creates
# %ProgramData%\gemrc, which no app may do.
# Loading Msys2Installation, whose class includes Colors, and
# DllDirectory, which requires win32/dll_directory, loads the files
# RubyInstaller's call loads, and DllDirectory.new converts the path to
# UTF-16LE for AddDllDirectory, which loads the same encodings.
#
# A Ruby Fledge builds itself has no RubyInstaller library, and keeps no
# DLL in its archdir: its extensions link their libraries statically,
# and the DLLs a gem compiled against MSYS2's libraries imports are in
# ruby_builtin_dlls (RuntimeBuilder::WindowsRuby::GEM_DLLS), which the
# launcher and ruby.exe add to Windows' search. Over such a Ruby these
# defaults add no folder to that search, as stock Ruby adds none.
if Gem.win_platform? && $LOAD_PATH.resolve_feature_path("ruby_installer/runtime")
  require "rbconfig"
  require "ruby_installer/runtime"
  RubyInstaller::Runtime.const_get(:Msys2Installation)
  RubyInstaller::Runtime::DllDirectory.new(RbConfig::CONFIG["rubyarchdir"])
end

# A bundled gem that the app's Gemfile does not name, such as irb for
# binding.irb, activates under Bundler as it does under bundle exec.
#
# Ruby's prelude.rb answers a binding.irb whose require "irb" fails with
# Gem::BUNDLED_GEMS.force_activate("irb"), which sets up a temporary
# bundle of the Gemfile's gems and irb, and never writes it to the
# lockfile (Definition.no_lock; prelude.rb lines 8 to 11 and
# bundled_gems.rb lines 247 to 292, at Ruby 4.1.0-preview1). In a frozen
# bundle that fails: Runtime#setup refuses a Gemfile with a gem the
# lockfile lacks ("You have added to the Gemfile: * irb"), and a frozen
# Definition#resolve takes only the lockfile's gems. A built app's
# .bundle/config freezes its bundle (Fledge::Bundle::SETTINGS), so that
# Bundler never touches the lockfile in a folder that may be read-only,
# where bundle exec on the developer's computer is not frozen. So while
# force_activate runs, and only on its thread, Bundler is told its bundle
# is not frozen; the temporary bundle is still never locked.
#
# The modules are anonymous, so an app sees no constant of Fledge's.
unfrozen = Module.new do
  def frozen_bundle?
    Thread.current[:__fledge_force_activate] ? false : super
  end
end
# bundled_gems.rb, which defines Gem::BUNDLED_GEMS, loads after this
# file, and reopens the module.
Gem.const_set(:BUNDLED_GEMS, Module.new) unless Gem.const_defined?(:BUNDLED_GEMS, false)
Gem::BUNDLED_GEMS.singleton_class.prepend(Module.new do
  define_method(:force_activate) do |gem|
    require "bundler"
    Bundler.singleton_class.prepend(unfrozen)
    Thread.current[:__fledge_force_activate] = true
    super(gem)
  ensure
    Thread.current[:__fledge_force_activate] = nil
  end
end)
