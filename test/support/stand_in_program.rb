# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "shellwords"
require "tmpdir"

# A stand-in for a program that Fledge runs by its path, such as a
# runtime's Ruby or NSIS's makensis: at the path a test gives, a program
# that runs the Ruby +source+ written beside it (the path, less any .exe,
# with .rb added) with this process's Ruby, passing on its arguments,
# environment, standard streams, and exit status. Elsewhere it is a shell
# script. On Windows, which runs no script by a program's path, it is a
# copy of a small launcher, compiled once a process with the C# compiler
# of the .NET Framework that every Windows 10 and 11 has; Windows runs it
# at a path with or without .exe.
module StandInProgram
  # The launcher's source: it runs RUBY on the .rb file beside it,
  # quoting each argument as the C runtime reads it back.
  LAUNCHER = <<~'CS'
    using System;
    using System.Diagnostics;
    using System.Linq;
    using System.Text;

    class StandIn {
      static string Quote(string argument) {
        if (argument.Length > 0 && argument.IndexOfAny(new[] { ' ', '\t', '"' }) < 0) return argument;
        var quoted = new StringBuilder("\"");
        int backslashes = 0;
        foreach (char c in argument) {
          if (c == '\\') { backslashes++; continue; }
          quoted.Append('\\', c == '"' ? backslashes * 2 + 1 : backslashes);
          backslashes = 0;
          quoted.Append(c);
        }
        return quoted.Append('\\', backslashes * 2).Append('"').ToString();
      }

      static int Main(string[] arguments) {
        string self = System.Reflection.Assembly.GetEntryAssembly().Location;
        string script = (self.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? self.Substring(0, self.Length - 4) : self) + ".rb";
        var start = new ProcessStartInfo(@"RUBY", string.Join(" ", new[] { script }.Concat(arguments).Select(Quote)));
        start.UseShellExecute = false;
        using (var ruby = Process.Start(start)) {
          ruby.WaitForExit();
          return ruby.ExitCode;
        }
      }
    }
  CS

  # Writes the stand-in at +path+, which runs +source+, and returns +path+.
  def self.write(path, source)
    FileUtils.mkdir_p(File.dirname(path))
    File.write("#{path.delete_suffix('.exe')}.rb", source)
    if Gem.win_platform?
      FileUtils.cp(launcher, path)
    else
      File.write(path, "#!/bin/sh\nexec #{Shellwords.escape(RbConfig.ruby)} \"${0%.exe}.rb\" \"$@\"\n")
      File.chmod(0o755, path)
    end
    path
  end

  # The launcher, compiled the first time a test of the process asks.
  def self.launcher
    @launcher ||= begin
      folder = Dir.mktmpdir("fledge-stand-in")
      at_exit { FileUtils.rm_rf(folder) }
      source = File.join(folder, "launcher.cs")
      # A block, since a replacement string reads a backslash and a digit
      # in Windows' path as a group of the match.
      File.write(source, LAUNCHER.sub("RUBY") { RbConfig.ruby.tr("/", "\\") })
      program = File.join(folder, "launcher.exe")
      root = ENV.fetch("SystemRoot", "C:\\Windows").tr("\\", "/")
      csc = Dir.glob(File.join(root, "Microsoft.NET", "Framework*", "v4.0.30319", "csc.exe")).first or
        raise "no C# compiler of the .NET Framework under #{root}"
      # csc reads a path that begins with a slash as an option.
      output, status = Open3.capture2e(csc, "/nologo", "/out:#{program.tr('/', '\\')}", source.tr("/", "\\"))
      raise "csc could not compile the stand-in's launcher:\n#{output}" unless status.success?

      program
    end
  end
end
