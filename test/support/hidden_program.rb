# frozen_string_literal: true

require "fileutils"
require "tmpdir"

# Hides one program from what a test runs, and no other: a system may keep
# them all in one folder, as Alpine keeps rustc and git in /usr/bin.
module HiddenProgram
  # Yields with +name+ hidden: where PATH leads to one, a file of its name
  # that no system can start comes first there, so that starting it raises a
  # SystemCallError, as starting a missing one does.
  def self.hide(name)
    path = ENV.fetch("PATH")
    found = path.split(File::PATH_SEPARATOR).product([name, "#{name}.exe"]).map { |folder, file| File.join(folder, file) }.find { |file| File.file?(file) }
    return yield unless found

    Dir.mktmpdir do |dir|
      stand_in = File.join(dir, File.basename(found))
      File.write(stand_in, "#!#{File.join(dir, 'no-such-program')}\n")
      FileUtils.chmod(0o755, stand_in)
      ENV["PATH"] = [dir, path].join(File::PATH_SEPARATOR)
      yield
    ensure
      ENV["PATH"] = path
    end
  end
end
