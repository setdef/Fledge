# frozen_string_literal: true

require "fileutils"

# A project with an entitlements file, for the tests of what a signed Mac app
# is allowed.
module EntitledApp
  FILE = "app.entitlements"

  WINDOWED = "kind \"windowed\"\nidentifier \"com.example.CoolApp\"\n"

  # Writes a project in +dir+ whose app asks for +values+ (the text of the
  # file, when a String), with +kdl+ in its fledge.kdl, and returns its
  # Fledge::App.
  def self.write(dir, values, kdl: WINDOWED)
    File.write(File.join(dir, "main.rb"), "puts 1\n")
    File.write(File.join(dir, "fledge.kdl"), "name \"Cool App\"\n#{kdl}macos { entitlements \"#{FILE}\" }\n")
    File.write(File.join(dir, FILE), values.is_a?(String) ? values : Fledge::PropertyList.dump(values))
    Fledge::App.at(dir)
  end
end
