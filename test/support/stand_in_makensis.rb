# frozen_string_literal: true

require_relative "stand_in_program"

# A stand-in for makensis, which writes, in place of a setup program, what
# it was given: its own name, the variables of its environment that decide
# how it reads names, and the script.
module StandInMakensis
  SOURCE = <<~'RUBY'
    script = File.binread(ARGV.last)
    out = script[/^OutFile "(.+)"/, 1].force_encoding(Encoding::UTF_8)
    given = %w[NSISDIR LC_ALL LC_CTYPE].map { |name| "#{name}=#{ENV[name]}\n" }
    File.binwrite(out, ["MZ #{File.basename($0)}\n", *given, script].join)
  RUBY

  # The entries of a runtime whose NSIS runs the stand-in, on Windows.
  def self.nsis
    Dir.mktmpdir do |dir|
      StandInProgram.write(File.join(dir, "makensis.exe"), SOURCE)
      Dir.children(dir).sort.map { |name| Fledge::Entry.file("tools/nsis/Bin/#{name}", File.binread(File.join(dir, name)), mode: 0o755) }
    end
  end

  # Writes into +folder+ the archive that a release publishes for
  # +computer+, with the stand-in in it, or the Ruby program +source+, and
  # returns its path.
  def self.write(folder, computer, source = SOURCE)
    Dir.mktmpdir do |dir|
      top = File.join(dir, "fledge-makensis")
      StandInProgram.write(File.join(top, "makensis"), source)
      Fledge::Archive.pack(top, to: File.join(folder, Fledge::Runtimes.makensis_name(computer)))
    end
  end
end
