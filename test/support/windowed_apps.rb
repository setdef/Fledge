# frozen_string_literal: true

require "fileutils"

# test/fixtures/windowed_app, which opts in to the opt-in runtimes so that
# its AppImage builds (ADR 111), and its copy that doesn't, which builds
# on the default runtimes with the installers a default app gets.
# test/integration/built_app_test.rb and windows_signed_build_test.rb build
# each where a feature has to work on both runtimes.
module WindowedApps
  SOURCE = File.expand_path("../fixtures/windowed_app", __dir__)

  # The installers a default Linux app can get: the AppImage needs the
  # opt-in runtime's AppImage runtime.
  DEFAULT_INSTALLERS = "installers dmg nsis deb rpm msix"

  # The project that the fixture is, whose runtime is the opt-in one.
  def self.opt_in = SOURCE

  # A copy of the fixture in the folder +into+, which doesn't opt in, and
  # whose path it returns.
  def self.default(into)
    FileUtils.mkdir_p(File.dirname(into))
    FileUtils.cp_r(SOURCE, into)
    path = File.join(into, "fledge.kdl")
    lines = File.readlines(path).grep_v(/\Aaccept-additional-license-obligations/)
    File.write(path, lines.map { |line| line.start_with?("installers ") ? "#{DEFAULT_INSTALLERS}\n" : line }.join)
    raise "the default copy of windowed_app still opts in" if Fledge::Config.load(into).opt_in_components?

    into
  end
end
