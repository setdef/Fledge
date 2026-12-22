# frozen_string_literal: true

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
end
