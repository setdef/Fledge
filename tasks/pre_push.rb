# frozen_string_literal: true

require "open3"
require "rbconfig"

# What the pre-push hook (.githooks/pre-push, CONTRIBUTING.md,
# "Committing to the trunk") does with a push: runs the fast check
# (bin/check) on the commits the push sends, since the commit of the
# remote's branch that they go onto, and refuses the push when the check
# fails. Git gives the hook one line for each ref pushed, on standard
# input: the local ref, the local commit, the remote ref, and the commit
# the remote ref has now, which is all zeros for a ref the remote lacks.
#
# A push of only tags and deletions runs no check. The check runs on the
# checkout it is started in, so a push is refused when it sends a commit
# that isn't checked out, or when the working tree holds anything the
# commit doesn't: the check would then say nothing about the commits it
# was asked to vouch for.
class PrePush
  # One ref of a push, as git's line for it says.
  Update = Data.define(:local_ref, :local_oid, :remote_ref, :remote_oid) do
    # Whether the push deletes the remote ref.
    def delete? = zero?(local_oid)

    # Whether the push sends a tag, which holds no commits to check.
    def tag? = remote_ref.start_with?("refs/tags/")

    private def zero?(oid) = oid.match?(/\A0+\z/)
  end

  # Raised for a push the check can't vouch for.
  class Refusal < StandardError; end

  # A hook for the checkout at +root+, reading git's lines from +input+
  # and writing what it refuses to +err+. +check+ is the command that
  # checks, to which the base is added when there is one.
  def initialize(root: File.expand_path("..", __dir__), input: $stdin, err: $stderr, check: [RbConfig.ruby, "bin/check"])
    @root = root
    @input = input
    @err = err
    @check = check
  end

  # Checks the push and returns the hook's exit status: 0 to let it go,
  # 1 to refuse it.
  def run
    (bases.all? { |base| check(base) }) ? 0 : 1
  rescue Refusal => e
    @err.puts "pre-push: #{e.message}"
    1
  end

  # The remote's commits the checks compare with, one for each distinct
  # one, and nil for the ones the check finds itself (bin/check's
  # default): a ref the remote lacks, and a commit this clone hasn't
  # fetched. Raises Refusal when the push can't be checked.
  private def bases
    pushed = updates.reject { |update| update.delete? || update.tag? }
    return [] if pushed.empty?

    ensure_checked_out(pushed)
    pushed.map { |update| base(update) }.uniq
  end

  private def updates
    @input.each_line.map { |line| Update.new(*line.split) }
  end

  private def ensure_checked_out(pushed)
    head = git("rev-parse", "HEAD")
    pushed.each do |update|
      next if update.local_oid == head

      raise Refusal, "#{update.local_ref} is at #{update.local_oid}, but #{head || 'no commit'} is checked out, and the check runs on the checkout. Check it out and push again."
    end
    changes = git("status", "--porcelain", "--untracked-files=normal")
    changes == "" or
      raise Refusal, "the working tree has changes that no commit holds, and the check runs on the checkout. Commit or remove them and push again:\n#{changes}"
  end

  private def base(update)
    update.remote_oid unless git("cat-file", "-e", "#{update.remote_oid}^{commit}").nil?
  end

  private def check(base)
    command = [*@check, *base]
    system(repository_variables, *command, chdir: @root) or begin
      @err.puts "pre-push: #{command.join(' ')} failed, so the push is refused."
      false
    end
  end

  # Git sets GIT_DIR and its like in a hook's environment, for the
  # repository the push is from. Every git command a test of the check
  # starts in another repository would then work in this one, so the
  # check starts without them: each is a variable to unset.
  private def repository_variables
    git("rev-parse", "--local-env-vars").split.to_h { |name| [name, nil] }
  end

  # What git prints for +args+ in the checkout, without its trailing
  # newline, or nil when git fails.
  private def git(*)
    out, _err, status = Open3.capture3("git", *, chdir: @root)
    out.chomp if status.success?
  end
end

exit PrePush.new.run if $PROGRAM_NAME == __FILE__
