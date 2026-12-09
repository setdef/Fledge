# frozen_string_literal: true

require_relative "../../tasks/mobile_parity"
require_relative "shared_builds"

# The debug APK of a developer's app, for the Android integration tests
# that install one on the attached device
# (test/integration/mobile_linked_symbols_test.rb,
# mobile_built_files_test.rb, and mobile_ffi_extconf_test.rb), built as
# tasks/mobile_parity.rb builds the examples: fledge android project
# writes the app's Gradle project, and Gradle's assembleDebug builds it.
#
# CI runs these tests on two emulators, one with 4 KB pages and one with
# 16 KB, from one runtime and one checkout, and names one folder for
# both runs' builds (ParallelRuns::BUILDS), so each app is built once a
# run and installed on both (issue 307, requirement 16); the pages
# differ only where the app runs.
module AndroidAPKs
  # The debug APK of +app+ (a MobileParity::App), built from the
  # runtimes in +runtimes+, and the Gradle project it was built in: the
  # first build this run made of an app of that name, since each test
  # gives its app a name of its own.
  def debug_apk(app, runtimes:)
    SharedBuilds.current.fetch("android debug APK #{app.name}") do |out|
      project = MobileParity.projects("android", runtimes:, out: File.join(out, "dist"), apps: [app]).fetch(app)
      log = File.join(out, "gradle.log")
      built = system(File.join(project, "gradlew"), "--no-daemon", "--project-dir", project, "assembleDebug", out: log, err: %i[child out])
      assert built, "Gradle built #{app.name}:\n#{MobileParity::Android.gradle_failure(File.read(log))}"
      apk = Dir.glob(File.join(project, "build", "outputs", "apk", "debug", "*-debug.apk")).first or flunk "Gradle built no debug APK"
      [apk, project]
    end
  end
end
