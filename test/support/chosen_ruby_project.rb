# frozen_string_literal: true

require "fileutils"
require_relative "../../tasks/chosen_rubies"

# A project that chose one of the releases of Outfit's that Fledge's kits
# were not tested with (tasks/chosen_rubies.rb), for the tests that build
# its app: test/integration/chosen_rubies_test.rb for a desktop and
# test/integration/phone_chosen_ruby_test.rb for the phones. Its gem,
# test/fixtures/cpp_extension's, has a C++ extension, which compiles for the
# chosen ruby. A test that includes it says what it lacks with #lacking.
module ChosenRubyProject
  # Whose gem the project has.
  CENSUS = File.expand_path("../fixtures/cpp_extension", __dir__)

  # The release of the pin named +pin+.
  def release(pin)
    ChosenRubies.releases.fetch(pin)
  end

  # The name of the archive of +release+ that this computer has for
  # +platform+'s kit in the folder +runtimes+. Says what is lacking when it
  # has none, and skips the test when the kit is of another line of Ruby
  # than the release.
  def archive(release, platform, runtimes, opt_in:)
    kit = File.join(runtimes, Fledge::Runtimes.kit_name(platform, opt_in:))
    lacking("no #{File.basename(kit)} in #{runtimes}; run bundle exec rake runtime") unless File.file?(kit)
    tested = Fledge::RuntimeJoin::Kit.read(kit).name
    misfit = release.misfit(tested) and skip misfit
    name = release.beside(tested)
    there = File.join(release.choice.folder, name.to_s)
    lacking("no #{there} in #{runtimes}; run bundle exec ruby tasks/chosen_rubies.rb #{runtimes}") unless File.file?(File.join(runtimes, there))
    name
  end

  # The version of Ruby in the archive +name+, as RUBY_DESCRIPTION gives it.
  def version(name)
    name[/\Aruby-(\d+\.\d+\.\d+(?:-\w+)?)\./, 1].delete("-")
  end

  # Writes the project at +root+, whose fledge.kdl chooses +choice+ and has
  # the lines +config+ too, with +files+ (a text by its path), and returns
  # +root+.
  def write_project(root, choice, opt_in:, config:, files:)
    FileUtils.cp_r(CENSUS, root)
    files.each { |path, text| File.write(File.join(root, path), text) }
    opting_in = "accept-additional-license-obligations { opt-in-components }\n" if opt_in
    File.write(File.join(root, "fledge.kdl"), "#{choice.node}\n#{opting_in}#{config}")
    root
  end
end
