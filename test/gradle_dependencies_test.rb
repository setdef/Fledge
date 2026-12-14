# frozen_string_literal: true

require "stringio"
require_relative "test_helper"
require_relative "../tasks/gradle_dependencies"

# How CI keeps its Gradle builds off Maven Central and Google's
# repository: a read-only dependency cache seeded once, builds that run
# --offline from it, and metadata that checks every artifact's SHA-256.
# Gradle itself runs in CI's gradle-dependencies job and in the jobs that
# restore its store; here a runner stands in for it.
class GradleDependenciesTest < Minitest::Test
  AGP = "7.7.7"

  def test_a_build_runs_offline_exactly_when_a_read_only_cache_holds_its_dependencies
    assert_equal ["--offline"], GradleDependencies.offline_arguments({ "GRADLE_RO_DEP_CACHE" => "/store" })
    assert_empty GradleDependencies.offline_arguments({})
  end

  def test_jar_is_the_one_in_the_jdk_that_java_home_names_or_else_on_the_path
    assert_equal File.join("/jdk", "bin", "jar"), GradleDependencies.jar({ "JAVA_HOME" => "/jdk" })
    assert_equal "jar", GradleDependencies.jar({})
  end

  def test_the_metadata_goes_into_a_project_whose_plugin_is_the_pinned_one
    in_tmp do |dir|
      project = write_project(dir, "app", AGP)
      GradleDependencies.verify(project, sources: sources(dir), metadata: metadata(dir))

      assert_equal "<metadata/>", File.read(File.join(project, "gradle", "verification-metadata.xml"))
    end
  end

  def test_a_project_of_another_plugin_gets_no_metadata_because_it_lists_another_projects_dependencies
    in_tmp do |dir|
      project = write_project(dir, "old", "6.6.6")
      GradleDependencies.verify(project, sources: sources(dir), metadata: metadata(dir))

      refute_path_exists File.join(project, "gradle", "verification-metadata.xml")
    end
  end

  def test_a_project_with_metadata_of_its_own_keeps_it
    in_tmp do |dir|
      project = write_project(dir, "app", AGP)
      FileUtils.mkdir_p(File.join(project, "gradle"))
      File.write(File.join(project, "gradle", "verification-metadata.xml"), "mine")
      GradleDependencies.verify(project, sources: sources(dir), metadata: metadata(dir))

      assert_equal "mine", File.read(File.join(project, "gradle", "verification-metadata.xml"))
    end
  end

  def test_the_seeder_builds_the_aar_then_the_app_and_stores_the_cache_and_the_wrappers_distribution
    in_tmp do |dir|
      calls = []
      seeder(dir, calls).seed(File.join(dir, "store"))

      aar, _, app = calls
      assert_equal %w[assembleRelease], aar[:tasks]
      assert_equal %w[assembleDebug assembleRelease bundleDebug bundleRelease], app[:tasks]
      assert_includes aar[:command], "-Pfledge.agp=#{AGP}"
      assert_equal "", aar[:env]["GRADLE_RO_DEP_CACHE"].to_s, "it fetches, so no read-only cache stands in for the network"
      assert_equal aar[:env]["GRADLE_USER_HOME"], app[:env]["GRADLE_USER_HOME"], "the app shares the AAR's home, so the store holds what each fetched"
      assert_equal "jar", File.read(File.join(dir, "store", "modules-2", "files-2.1", "a.jar"))
      assert_path_exists File.join(dir, "store", "wrapper", "dists", "gradle", "ok")
      refute_path_exists File.join(dir, "store", "modules-2", "modules-2.lock")
      refute_path_exists File.join(dir, "store", "modules-2", "gc.properties")
    end
  end

  # Gradle checks a pom or module file only when it downloads it, so a file
  # that an earlier build in a home fetched goes unchecked, and unrecorded,
  # for a later build in that home. A fresh home, as a developer's and
  # installed.yml's is, downloads every file of the app's build.
  def test_the_app_is_built_once_in_a_home_that_no_other_build_has_used_so_that_every_file_it_takes_is_checked
    in_tmp do |dir|
      calls = []
      seeder(dir, calls).seed(File.join(dir, "store"))

      aar, alone, app = calls
      assert_equal alone[:tasks], app[:tasks]
      refute_equal alone[:project], app[:project]
      assert_equal 2, calls.map { |call| call[:env]["GRADLE_USER_HOME"] }.uniq.size
      refute_equal aar[:env]["GRADLE_USER_HOME"], alone[:env]["GRADLE_USER_HOME"]
      assert_empty alone[:home_before], "nothing was in its home before it ran"
      assert_equal "<metadata/>", alone[:started_with]
      assert alone[:aar], "it takes the AAR project's AAR, which its build needs"
    end
  end

  def test_the_seeder_builds_the_template_with_its_marks_filled_and_the_metadata_in_it
    in_tmp do |dir|
      calls = []
      seeder(dir, calls).seed(File.join(dir, "store"))

      app = calls.last
      assert_includes app[:settings], "version '#{AGP}'"
      assert_equal "<metadata/>", app[:started_with]
      assert app[:aar], "the AAR project's AAR is the app's runtime"
    end
  end

  def test_the_seeder_gives_the_app_every_library_its_template_lists
    in_tmp do |dir|
      calls = []
      seeder(dir, calls).seed(File.join(dir, "store"))

      assert_equal %w[FledgeRuby.aar OutfittedRuby.aar], calls.last[:libs]
    end
  end

  def test_the_seeder_gives_the_app_every_library_the_real_template_lists
    in_tmp do |dir|
      calls = []
      seeder(dir, calls, template: GradleDependencies::APP_TEMPLATE).seed(File.join(dir, "store"))

      listed = File.read(File.join(GradleDependencies::APP_TEMPLATE, "fledge.gradle")).scan(%r{'libs/([^']+\.aar)'}).flatten.uniq.sort
      refute_empty listed
      assert_equal listed, calls.last[:libs]
    end
  end

  def test_a_library_the_aar_project_builds_is_not_replaced_by_a_stand_in
    in_tmp do |dir|
      calls = []
      seeder(dir, calls).seed(File.join(dir, "store"))

      assert_equal "aar", calls.last[:library_bytes]
    end
  end

  def test_a_stand_in_is_packed_by_the_jdks_jar_from_a_manifest_that_names_a_package_of_its_own
    in_tmp do |dir|
      jars = []
      seeder(dir, [], jars:).seed(File.join(dir, "store"))

      assert_equal 1, jars.size
      command, manifest = jars.first
      assert_equal %w[--create --no-manifest --file], command.first(3)
      assert_equal "AndroidManifest.xml", command.last
      assert_includes manifest, 'package="org.example.seed.outfittedruby"'
    end
  end

  def test_the_seeder_asks_gradle_for_patience_with_the_repositories
    in_tmp do |dir|
      homes = []
      seeder(dir, [], on_run: -> (env) { homes << File.read(File.join(env["GRADLE_USER_HOME"], "gradle.properties")) }).seed(File.join(dir, "store"))

      assert_includes homes.first, "systemProp.org.gradle.internal.repository.max.tentatives=7"
      assert_includes homes.first, "systemProp.org.gradle.internal.repository.initial.backoff=10000"
    end
  end

  def test_a_build_that_fails_is_tried_again_in_the_same_home_and_the_seeder_says_so
    in_tmp do |dir|
      out = StringIO.new
      failures = [true, true]
      calls = []
      seeder(dir, calls, out:, fail_when: -> (call) { failures.shift && call[:tasks] == %w[assembleRelease] }).seed(File.join(dir, "store"))

      assert_equal 5, calls.size
      assert_includes out.string, "Try 1 of 3 failed"
      assert_includes out.string, "Try 2 of 3 failed"
    end
  end

  def test_a_build_that_never_succeeds_raises_and_stores_nothing
    in_tmp do |dir|
      error = assert_raises(RuntimeError) { seeder(dir, [], fail_when: -> (_) { true }).seed(File.join(dir, "store"), tries: 2) }

      assert_equal "Gradle failed 2 times", error.message
      refute_path_exists File.join(dir, "store")
    end
  end

  def test_writing_makes_gradle_write_the_metadata_and_keeps_the_apps_for_the_next_system
    in_tmp do |dir|
      calls = []
      seeder(dir, calls, write: true).seed(File.join(dir, "store"), write: true)

      aar, alone, app = calls
      [aar, alone].each { |call| assert_includes call[:command].join(" "), "--write-verification-metadata sha256" }
      refute_includes app[:command], "--write-verification-metadata", "the app's build in the shared home only checks what the fresh home's build wrote"
      assert_equal "<written/>", File.read(metadata(dir)), "the generated metadata replaces the one the next system adds to"
      assert_equal "<metadata/>", alone[:started_with], "what other systems' builds wrote is the start of this one's"
      assert_equal "<written/>", app[:started_with]
    end
  end

  METADATA = [File.join(GradleDependencies::AAR_PROJECT, GradleDependencies::VERIFICATION), GradleDependencies::APP_METADATA].freeze

  # Gradle refuses a file whose XML is malformed ("Unable to read
  # dependency verification metadata"), and XML forbids two hyphens inside
  # a comment, which a command's option is easy to write there.
  def test_the_metadata_files_comments_hold_no_two_hyphens_in_a_row
    METADATA.each do |path|
      comments = File.read(path).scan(/<!--(.*?)-->/m).flatten

      refute_empty comments, path
      comments.each { |comment| refute_includes comment, "--", path }
    end
  end

  # The plugin fetches aapt2 for the system it runs on, and CI builds on all
  # three, so each file checks all three.
  def test_the_metadata_files_check_aapt2_for_every_system_ci_builds_on
    METADATA.each do |path|
      text = File.read(path)

      %w[linux osx windows].each do |system|
        assert_match(/<artifact name="aapt2-[\d.-]+-#{system}\.jar">\s*<sha256 value="\h{64}"/, text, "#{path} lacks aapt2 for #{system}")
      end
    end
  end

  private def in_tmp(&) = Dir.mktmpdir("gradle-dependencies-test", &)

  private def sources(dir)
    File.join(dir, "sources.yml").tap { |path| File.write(path, YAML.dump("mobile" => { "agp" => AGP })) }
  end

  private def metadata(dir)
    File.join(dir, "metadata.xml").tap { |path| File.write(path, "<metadata/>") unless File.exist?(path) }
  end

  private def write_project(dir, name, plugin)
    FileUtils.mkdir_p(File.join(dir, name))
    File.write(File.join(dir, name, "settings.gradle"), "plugins { id 'com.android.application' version '#{plugin}' }\n")
    File.join(dir, name)
  end

  # A template and an AAR project in +dir+, and a seeder whose runner
  # records each build, makes what Gradle would (the AAR, a dependency
  # cache, a distribution, and, when asked to write, the metadata), and
  # fails when +fail_when+ says so.
  private def seeder(dir, calls, out: StringIO.new, fail_when: -> (_) { false }, on_run: -> (_) {}, write: false, template: fake_template(dir), jars: [])
    runner = lambda do |env, wrapper, *command|
      next pack(command, jars) if File.basename(wrapper) == "jar"

      call = record(env, wrapper, command, metadata(dir))
      calls << call
      on_run.call(env)
      next false if fail_when.call(call) || lacks_a_listed_library?(call)

      produce(env, command, call, dir)
      true
    end
    GradleDependencies.new(runner:, out:, sources: sources(dir), metadata: metadata(dir), aar_project: File.join(dir, "aar"), template:)
  end

  # What the JDK's jar does with the arguments the seeder gives it: makes
  # the file, and keeps the command and the manifest it was given.
  private def pack(command, jars)
    folder = command[command.index("-C") + 1]
    FileUtils.touch(command[command.index("--file") + 1])
    jars << [command, File.read(File.join(folder, command.last))]
    true
  end

  # A template whose build script lists two libraries, as the real one does.
  private def fake_template(dir)
    File.join(dir, "template").tap do |template|
      FileUtils.mkdir_p(template)
      File.write(File.join(template, "settings.gradle"), "plugins { id 'com.android.application' version '@@AGP@@' }\nrootProject.name = '@@PROJECT_NAME@@'\n")
      File.write(File.join(template, "fledge.gradle"), "dependencies {\n    implementation files('libs/FledgeRuby.aar', 'libs/OutfittedRuby.aar')\n}\n")
      File.write(File.join(template, "gradlew"), "")
      File.binwrite(File.join(template, "wrapper.jar"), "@@AGP@@")
    end
  end

  # What Gradle does with the app's build: it stops at once on a library
  # that the build script lists and the project lacks. The AAR project's
  # build lists none.
  private def lacks_a_listed_library?(call)
    script = File.join(call[:project], "fledge.gradle")
    return false unless File.exist?(script)

    File.read(script).scan(%r{'libs/([^']+\.aar)'}).flatten.any? { |name| !File.exist?(File.join(call[:project], "libs", name)) }
  end

  private def record(env, wrapper, command, metadata)
    project = command[command.index("--project-dir") + 1]
    tasks = command.grep(/\Aassemble|\Abundle/)
    started = File.read(File.join(project, "gradle", "verification-metadata.xml")) if File.exist?(File.join(project, "gradle", "verification-metadata.xml"))
    settings = File.read(File.join(project, "settings.gradle")) if File.exist?(File.join(project, "settings.gradle"))
    libs = File.join(project, "libs")
    library = File.join(libs, "FledgeRuby.aar")
    call = { env:, wrapper:, command:, project:, tasks:, metadata:, settings: }
    home_before = Dir.glob(File.join(env.fetch("GRADLE_USER_HOME"), "**", "*")).reject { |path| path.end_with?("gradle.properties") }
    call.merge(home_before:, started_with: started, aar: File.exist?(library), libs: (Dir.children(libs).sort if File.directory?(libs)),
      library_bytes: (File.read(library) if File.exist?(library)))
  end

  private def produce(env, command, call, dir)
    home = env.fetch("GRADLE_USER_HOME")
    FileUtils.mkdir_p(File.join(home, "caches", "modules-2", "files-2.1"))
    File.write(File.join(home, "caches", "modules-2", "files-2.1", "a.jar"), "jar")
    File.write(File.join(home, "caches", "modules-2", "modules-2.lock"), "")
    File.write(File.join(home, "caches", "modules-2", "gc.properties"), "")
    FileUtils.mkdir_p(File.join(home, "wrapper", "dists", "gradle"))
    File.write(File.join(home, "wrapper", "dists", "gradle", "ok"), "")
    build = command.grep(/\A-Pfledge\.buildDir=/).first&.delete_prefix("-Pfledge.buildDir=")
    if build
      FileUtils.mkdir_p(File.join(build, "outputs", "aar"))
      File.write(File.join(build, "outputs", "aar", "FledgeRuby-release.aar"), "aar")
    end
    return unless command.include?("--write-verification-metadata") && call[:tasks] != %w[assembleRelease]

    FileUtils.mkdir_p(File.join(call[:project], "gradle"))
    File.write(File.join(call[:project], "gradle", "verification-metadata.xml"), "<written/>")
  end
end
