# frozen_string_literal: true

require "stringio"
require_relative "../../tasks/fledge_app"

# A folder of Fledge that build-tools can put in an app
# (Fledge::Assembly::FledgeTool): this checkout's project as
# tasks/fledge_app.rb stages it for Fledge's app, with a stand-in for the
# notices of the Rust code in Fledge's gems, which only that app's build
# writes.
module FledgeFolder
  ROOT = File.expand_path("../..", __dir__)

  def self.write(directory)
    root = FledgeApp.stage(root: ROOT, to: File.join(directory, "fledge source"))
    File.write(File.join(root, "NOTICES.txt"), "The notices of the Rust code, stood in for\n")
    root
  end

  # Runs fledge build with +arguments+, for an app that build-tools puts that
  # folder of Fledge in, written to +directory+. The compilers it starts get
  # +env+ too, as they inherit this process's environment. Returns the exit
  # status, and what the build says.
  def self.build(directory, *arguments, env: {})
    err = StringIO.new
    saved = env.to_h { |name, _| [name, ENV.fetch(name, nil)] }
    ENV.update(env)
    status = Fledge::CLI::Build.new(out: StringIO.new, err:, fledge: Fledge::Assembly::FledgeTool.new(write(directory))).call(arguments)
    [status, err.string]
  ensure
    ENV.update(saved)
  end
end
