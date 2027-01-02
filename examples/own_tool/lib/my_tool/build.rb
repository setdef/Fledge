# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

# lib/my_tool/build.rb of a tool that builds apps with Fledge.
require_relative "fledge"

module MyTool
  # Builds the app of the project in +project+ into +out+, and returns the
  # archive's path.
  def self.build(project, out)
    command = [Fledge.program, "build", "--out", File.expand_path(out), File.expand_path(project)]
    paths = IO.popen(command, &:readlines)
    raise "fledge build exited with #{Process.last_status.exitstatus}" unless Process.last_status.success?

    paths.first.chomp
  end
end
