# frozen_string_literal: true

require "open3"
require "tmpdir"

# The environment in which git ignores the files that the check before a
# push leaves out, those git neither tracks nor ignores. REUSE and Alibi
# read every file git doesn't ignore, and each asks git which. They run
# with core.excludesFile set, through the variables git reads
# configuration from (GIT_CONFIG_COUNT, git 2.31), to a file that lists
# what the person's own excludes file does and then the files to leave out.
module UntrackedExcludes
  # Yields the variables with which git, in the repository at +root+,
  # ignores +paths+ too: files, and folders ending in "/". +env+ holds
  # any such settings already made, which stay.
  def self.environment(root, paths, env: ENV)
    return yield({}) if paths.empty?

    Dir.mktmpdir("check-excludes") do |dir|
      excludes = File.join(dir, "excludes")
      File.binwrite(excludes, "#{[own(root), *paths.map { |path| pattern(path) }].join("\n")}\n")
      count = env.fetch("GIT_CONFIG_COUNT", "0").to_i
      yield "GIT_CONFIG_COUNT" => (count + 1).to_s, "GIT_CONFIG_KEY_#{count}" => "core.excludesFile", "GIT_CONFIG_VALUE_#{count}" => excludes
    end
  end

  # The line of an excludes file that matches +path+ and nothing else.
  private_class_method def self.pattern(path)
    "/#{path.b.gsub(/[\\*?\[]| (?= *\z)/) { |special| "\\#{special}" }}"
  end

  # What the person's excludes file holds, which the file in its place
  # must list too (gitignore(5): core.excludesFile, by default
  # $XDG_CONFIG_HOME/git/ignore).
  private_class_method def self.own(root)
    named, _err, status = Open3.capture3("git", "config", "--path", "core.excludesFile", chdir: root)
    path = status.success? ? File.expand_path(named.chomp, root) : File.join(ENV.fetch("XDG_CONFIG_HOME") { File.join(Dir.home, ".config") }, "git", "ignore")
    File.file?(path) ? File.binread(path) : ""
  end
end
