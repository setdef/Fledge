# frozen_string_literal: true

module Fledge
  class NativeBuild
    # What a Ruby of a build for another platform loads so that, on a Windows
    # computer, it starts a shell script by its path, such as a library's
    # <tt>configure</tt> (NativeBuild::TargetPlatform). CROSS_COMPILING is
    # that computer's platform.
    #
    # Windows reads no <tt>#!</tt> line, so whatever starts such a script
    # there has to put <tt>sh</tt> before it. A gem does that for a Windows
    # computer by asking RUBY_PLATFORM, as mini_portile2 does, and in a build
    # for another platform that constant is the other platform's.
    module ShellScripts # :nodoc:
      SOURCE = <<~'RUBY'
        if CROSS_COMPILING.match?(/mingw|mswin/)
          module FledgeShellScripts
            SHELL_LINE = /\A#!\s*(?:\S*\/)?(?:env\s+)?(?:ba|da)?sh\b/

            # A name with no folder is looked for on PATH, as a program is.
            def self.script?(path, folder)
              return false unless String === path && path.match?(%r{[/\\]})

              file = File.expand_path(path, folder)
              File.file?(file) && SHELL_LINE.match?(File.binread(file, 128).to_s)
            end

            # One string that Ruby or a shell splits into a program and its
            # arguments, or that is a program's whole path.
            def self.line(line, folder)
              return "sh \"#{line}\"" if script?(line, folder)

              script?(line[/\A\s*(?:"([^"]*)"|(\S+))/] && ($1 || $2), folder) ? "sh #{line}" : line
            end

            # The arguments of spawn or system, which may begin with an
            # environment and end with options.
            def self.command(command, chdir = nil)
              words = command.dup
              env = words.first.respond_to?(:to_hash) ? [words.shift] : []
              options = words.last.respond_to?(:to_hash) ? [words.pop] : []
              folder = File.expand_path(chdir || options.first&.to_hash&.[](:chdir) || ".")
              if script?(words.first, folder)
                words.unshift("sh")
              elsif words.size == 1 && String === words.first
                words = [line(words.first, folder)]
              end
              [*env, *words, *options]
            end

            module Starts
              def spawn(*command, **options) = super(*FledgeShellScripts.command(command, options[:chdir]), **options)

              def system(*command, **options) = super(*FledgeShellScripts.command(command, options[:chdir]), **options)

              def `(line) = super(FledgeShellScripts.line(line, Dir.pwd))
            end

            # popen takes the command as one argument, a string or an array,
            # after an environment it may have.
            module Popen
              def popen(*arguments, **options, &block)
                at = arguments.first.respond_to?(:to_hash) ? 1 : 0
                folder = File.expand_path(options[:chdir] || ".")
                case (command = arguments[at])
                when Array then arguments[at] = FledgeShellScripts.command(command, options[:chdir])
                when String then arguments[at] = FledgeShellScripts.line(command, folder)
                end
                super(*arguments, **options, &block)
              end
            end
          end
          Kernel.prepend(Module.new { include FledgeShellScripts::Starts; private :spawn, :system, :` })
          [Kernel, Process].each { |receiver| receiver.singleton_class.prepend(FledgeShellScripts::Starts) }
          IO.singleton_class.prepend(FledgeShellScripts::Popen)
        end
      RUBY
    end
  end
end
