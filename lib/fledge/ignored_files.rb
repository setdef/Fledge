# frozen_string_literal: true

require "open3"
require "tmpdir"
require_relative "command"
require_relative "error"
require_relative "git_checkout"

module Fledge
  # The files and folders git ignores in a folder a developer works in.
  #
  # What git ignores is what a developer has said is not the project: a
  # <tt>.env</tt> with credentials, logs, an editor's settings. Which files
  # those are depends on more than the <tt>.gitignore</tt> beside them: one
  # in each folder, the repository's <tt>info/exclude</tt>, the developer's
  # own excludes file, and the index, since a file git tracks is never
  # ignored.
  #
  # This class asks git, once for each repository: the one that holds the
  # folder, and each one inside it, such as a submodule, for its own files.
  # Where no repository holds the folder, as in a container that got a copy
  # without <tt>.git</tt>, or the one that does ignores the whole folder,
  # git reads the folder's <tt>.gitignore</tt> files against an empty
  # repository. Git isn't run for a folder with neither a repository nor a
  # <tt>.gitignore</tt>, since git could ignore nothing in it; one in a
  # folder that its owner leaves out doesn't count. When git is needed and
  # can't answer, it raises Fledge::Error, since an app that
  # shipped the files anyway would tell nobody.
  #
  # Use it to choose what of such a folder ships (Fledge::ProjectFiles).
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   ignored = Fledge::IgnoredFiles.new("my_app")
  #   ignored.holder(".env")            # => ".env"
  #   ignored.holder("log/2026/12.log") # => "log"
  #   ignored.holder("main.rb")         # => nil
  #--
  # SPDX-SnippetEnd
  #++
  class IgnoredFiles
    # What would point git at another repository than the one its folder is
    # in, as a hook's environment does for a build that a hook starts, and
    # the language of the one message this class reads.
    ENVIRONMENT = GitCheckout::ENVIRONMENT.merge("GIT_COMMON_DIR" => nil, "GIT_OBJECT_DIRECTORY" => nil,
      "GIT_ALTERNATE_OBJECT_DIRECTORIES" => nil, "GIT_PREFIX" => nil, "LC_ALL" => "C").freeze

    # core.fsmonitor may name a program, which git would run, and a
    # project's .git/config is not the developer's to have read. Without
    # core.longpaths, Git for Windows passes over a path longer than 260
    # characters with a warning and succeeds, so the file would ship.
    OPTIONS = %w[-c core.fsmonitor=false -c core.longpaths=true].freeze

    # The command that lists what git ignores: a folder whose whole contents
    # are ignored as one name that ends in a slash.
    LIST = %w[ls-files --others --ignored --directory -z].freeze

    # How to go on without git.
    INSTALL = "An app leaves out the files git ignores, and only git can say which those are. Install git (https://git-scm.com), " \
      "or build a copy of the folder that has no .git and no .gitignore in it, which ships whole."

    # +path+ in the one form two spellings of a name share: git gives a
    # name composed (NFC) on macOS, where the disk and Ruby keep it as it
    # was written, and Ruby gives a path in the encoding of the system's
    # locale. A name that is not UTF-8 stays as it is.
    def self.spelled(path)
      text = path.dup.force_encoding(Encoding::UTF_8)
      (text.valid_encoding? ? text.unicode_normalize(:nfc) : text).b
    end

    # Creates the answer for the folder +root+. Git is first run when a
    # path is asked for, or by #ask. A <tt>.gitignore</tt> at or below a
    # path (relative to +root+) for which +leave_out+ is true is no reason
    # to run git.
    def initialize(root, leave_out: -> (_path) { false })
      @root = root
      @leave_out = leave_out
      @lists = {} # : Hash[String, Set[String]]
      @holders = {} # : Hash[String, String?]
    end

    # Asks git about the folder now, so that a build that git can't answer
    # fails before it does anything slow.
    def ask
      list(".")
      self
    end

    # What git ignores that is +path+ or holds it, the topmost, or +nil+
    # when git does not ignore +path+. Paths are relative to the folder,
    # with <tt>/</tt> between names.
    def holder(path)
      @holders.fetch(path) { @holders[path] = find_holder(path) }
    end

    private def find_holder(path)
      folder = File.dirname(path)
      above = holder(folder) unless folder == "."
      return above if above

      repository = repository(folder)
      path if list(repository).include?(IgnoredFiles.spelled((repository == ".") ? path : path.delete_prefix("#{repository}/")))
    end

    # The folder nearest +folder+, from it up, that holds a repository of
    # its own, or the root.
    private def repository(folder)
      (folder == "." || File.exist?(File.join(@root, folder, ".git"))) ? folder : repository(File.dirname(folder))
    end

    private def list(repository)
      @lists[repository] ||= begin
        folder = (repository == ".") ? @root : File.join(@root, repository)
        ignored_in(folder).to_set { |name| IgnoredFiles.spelled(name.chomp("/")) }
      end
    end

    # The names git ignores in +folder+. Git lists a folder it does not
    # ignore too, when everything in it is ignored, just before what it
    # holds; that name is dropped, since the folder itself may ship.
    private def ignored_in(folder)
      return [] unless in_repository?(folder) || gitignore?(folder)

      names = answer(folder).split("\0").sort
      names.reject.with_index(1) { |name, following| name.end_with?("/") && names[following].to_s.start_with?(name) }
    end

    # Whether +folder+ is in a repository: a <tt>.git</tt> is a file where
    # the repository is elsewhere, as a submodule's is, and else holds HEAD.
    private def in_repository?(folder)
      Pathname(folder).expand_path.ascend.any? { |above| File.file?(above.join(".git")) || File.exist?(above.join(".git/HEAD")) }
    end

    private def gitignore?(folder)
      found = Dir.glob("**/.gitignore", File::FNM_DOTMATCH, base: folder)
      found.any? { |name| !left_out?(Pathname(folder).join(name).relative_path_from(Pathname(@root))) }
    end

    private def left_out?(path)
      path.descend.any? { |above| @leave_out.call(above.to_s) }
    end

    # What git lists for +folder+. It is asked first whether it ignores the
    # folder itself, which it then prints the name of, since it can't list
    # what is in a folder it ignores.
    private def answer(folder)
      return by_gitignore(folder) unless git(folder, "check-ignore", ".", no: 1) == ""

      git(folder, *LIST, "--exclude-standard").to_s
    end

    private def by_gitignore(folder)
      return "" unless gitignore?(folder)

      Dir.mktmpdir("fledge-ignored") do |empty|
        git(empty, "init", "--quiet", "--bare", "--template=")
        git(folder, "--git-dir=#{empty}", "--work-tree=#{folder}", *LIST, "--exclude-per-directory=.gitignore").to_s
      end
    end

    # What git prints, run in +folder+, or +nil+ when no repository holds
    # the folder. Raises Fledge::Error with what git says when it exits
    # with any status but 0 and +no+, the one by which a question's answer
    # is no.
    private def git(folder, *, no: 0)
      output, said, status = Open3.capture3(ENVIRONMENT, "git", *OPTIONS, *, chdir: folder, binmode: true)
      said = said.force_encoding(Encoding::UTF_8).scrub.strip
      return output if [0, no].include?(status.exitstatus)
      return if said.match?(/^fatal: not a git repository/)

      raise Error, "git could not say which files it ignores in #{folder}, which an app leaves out:\n#{said}"
    rescue SystemCallError => e
      raise Command.missing(["git"], e, install: INSTALL)
    end
  end
end
