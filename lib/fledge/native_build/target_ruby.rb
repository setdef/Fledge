# frozen_string_literal: true

require_relative "shell_scripts"

module Fledge
  class NativeBuild
    # What the runtime's Ruby of this computer loads as it starts, and each
    # Ruby that a gem's build starts from it, when a gem is compiled for
    # another platform (NativeBuild::CrossRuby, which loads it with RUBYOPT).
    #
    # It loads the target runtime's <tt>rbconfig.rb</tt> in place of this
    # Ruby's, and then RubyGems, so that RubyGems, mkmf, a Rakefile,
    # mini_portile2, and a gem's own <tt>extconf.rb</tt> each read of
    # RbConfig what they read on the target. +RUBY_PLATFORM+ stays this
    # computer's. +CROSS_COMPILING+, which <tt>rbconfig.rb</tt> leaves +nil+,
    # has mkmf find a value by compiling alone and refuse +try_run+, as in
    # Ruby's own cross build, where it would otherwise start the target's
    # program here.
    module TargetRuby # :nodoc:
      SOURCE = ShellScripts::SOURCE + <<~'RUBY'
        unless defined?(FLEDGE_COMPUTER)
          require "rbconfig"
          FLEDGE_COMPUTER = { config: RbConfig::CONFIG, ruby: RbConfig.ruby }.freeze
          Object.send(:remove_const, :RbConfig)
          Object.send(:remove_const, :CROSS_COMPILING) if defined?(CROSS_COMPILING)
          CROSS_COMPILING = "for #{ENV.fetch('FLEDGE_RBCONFIG')}"
          load ENV.fetch("FLEDGE_RBCONFIG")

          # The programs of a Makefile's recipes are this computer's, and so
          # is the Ruby that a build starts again, whose name RbConfig.ruby
          # would end as the target's programs end. The linker and the
          # assembler have other names than on the target. A gem gives
          # host_alias to a configure script, which takes an empty one, as
          # Linux's rbconfig.rb has, to say that it can run what it compiles.
          [RbConfig::CONFIG, RbConfig::MAKEFILE_CONFIG].each do |config|
            %w[LD AS].each { |key| config[key] = ENV.fetch(key).dup }
            %w[host_alias target_alias].each { |key| config[key] = ENV.fetch("FLEDGE_TRIPLE").dup if RbConfig.expand(config[key].to_s.dup).empty? }
            %w[bindir ruby_install_name MAKEDIRS MKDIR_P INSTALL SHELL].each { |key| config[key] = FLEDGE_COMPUTER.fetch(:config).fetch(key).dup }
            config["EXECUTABLE_EXTS"] = FLEDGE_COMPUTER.fetch(:config)["EXECUTABLE_EXTS"].to_s.dup
          end
          RbConfig.define_singleton_method(:ruby) { FLEDGE_COMPUTER.fetch(:ruby) }

          # Gem.win_platform? answers for the target, by which a gem's build
          # chooses what to compile, and some choose by it how to start a
          # program too (rugged 1.9.8's extconf.rb), where only this
          # computer's way works.
          Process.singleton_class.prepend(Module.new do
            def spawn(*command, **options)
              windows = RUBY_PLATFORM.match?(/mingw|mswin/)
              group = options.delete(windows ? :pgroup : :new_pgroup)
              options[windows ? :new_pgroup : :pgroup] = true if group
              super
            end
          end)

          # Ruby tells an executable file by its name's end on Windows, and
          # mkmf asks whether a program for Linux that it linked is one.
          File.singleton_class.prepend(Module.new do
            def executable?(path)
              super || (File.file?(path) && File.binread(path, 4) == "\x7FELF".b)
            end
          end)

          # mkmf sets $mingw on a Windows computer, from RUBY_PLATFORM, and a
          # gem reads it to learn whether it is compiled for Windows, as puma
          # does.
          trace_var(:$mingw) do |given|
            $mingw = nil if given && !RbConfig::CONFIG.fetch("host_os").include?("mingw")
          end

          # Notes each library, header, and package of pkg-config that a gem's
          # build looks for, and whether it is there (Fledge::NativeBuild::Sought). mkmf reopens this module when
          # it loads, so what is prepended here comes before what it defines.
          module MakeMakefile
            prepend(Module.new do
              def have_library(library, *, &)
                super.tap { |found| fledge_note("library", library, found) }
              end

              def find_library(library, *, &)
                super.tap { |found| fledge_note("library", library, found) }
              end

              def have_header(header, *, &)
                super.tap { |found| fledge_note("header", header, found) }
              end

              def find_header(header, *)
                super.tap { |found| fledge_note("header", header, found) }
              end

              def pkg_config(package, *)
                super.tap { |found| fledge_note("package", package, found) }
              end

              # rb_sys runs Apple's tool on what it built wherever it finds
              # the tool, as on every Mac.
              def find_executable(name, *)
                super unless name == "install_name_tool"
              end

              private def fledge_note(kind, name, found)
                name = [*name].join(" ")
                File.write(ENV.fetch("FLEDGE_SOUGHT"), "#{found ? 'found' : 'missed'} #{kind} #{name}\n", mode: "a") unless name.empty?
              end
            end)
          end

          require "rubygems"
        end
      RUBY
    end
  end
end
