# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/gems"
require_relative "support/git_repos"

# What a build writes for a gem stays in the build's folders, wherever the
# links of the gem lead and whatever the gem says its name is.
class GemLinksTest < Minitest::Test
  def setup
    @dir = Fledge::LongPath.of(Dir.mktmpdir)
    @outside = File.join(@dir, "outside")
    FileUtils.mkdir_p(File.join(@outside, "ext"))
    File.write(File.join(@outside, "theirs.gemspec"), gemspec("theirs"))
    File.write(File.join(@outside, "ext", "extconf.rb"), "")
    @before = files(@outside)
  end

  def teardown
    assert_equal @before, files(@outside), "nothing outside the build changed"
    FileUtils.rm_rf(@dir)
  end

  def files(folder) = Dir.glob("**/*", base: folder).select { |path| File.file?(File.join(folder, path)) }.to_h { |path| [path, File.read(File.join(folder, path))] }

  def gemspec(name, extensions: [])
    "# as its author wrote it\nGem::Specification.new { |s| s.name = #{name.inspect}; s.version = '1.0'; s.summary = 'x'; s.authors = ['x']; s.extensions = #{extensions.inspect} }\n"
  end

  # A path gem +name+ in a folder of its own, with the links of +links+.
  def path_package(name, links: {}, extensions: [], glob: "{,*,*/*}.gemspec")
    folder = File.join(@dir, name)
    FileUtils.mkdir_p(folder)
    File.write(File.join(folder, "#{name}.gemspec"), gemspec(name, extensions:)) unless links.key?("#{name}.gemspec") || glob != "{,*,*/*}.gemspec"
    links.each { |link, target| File.symlink(target, File.join(folder, link)) }
    Fledge::PathPackage.new(Fledge::PathGem.new(name:, version: "1.0", folder:, app_path: name, glob:, inside: false))
  end

  # Yields with git told to make the links it checks out, which on Windows it
  # makes only where it is.
  def checking_out_links
    told = { "GIT_CONFIG_COUNT" => "1", "GIT_CONFIG_KEY_0" => "core.symlinks", "GIT_CONFIG_VALUE_0" => "true" }
    kept = told.to_h { |name, _| [name, ENV.fetch(name, nil)] }
    ENV.update(told)
    yield
  ensure
    ENV.update(kept) if kept
  end

  # As Bundler does, a build evaluates every gemspec of a repository and
  # writes it back. One in a folder that a link leads to isn't the
  # repository's.
  def test_a_git_gems_gemspecs_are_written_only_in_its_checkout
    root, = FakeRepo.write(@dir, "repo", gems: { "greet" => { "lib/greet.rb" => "" } })
    File.symlink(@outside, File.join(root, "docs"))
    File.symlink(File.join(@outside, "theirs.gemspec"), File.join(root, "theirs.gemspec"))
    FakeRepo.git(root, "add", ".")
    FakeRepo.git(root, "-c", "user.name=Fledge", "-c", "user.email=fledge@example.com", "commit", "--quiet", "-m", "Links")
    gem = Fledge::GitGem.new(name: "greet", version: "1.0", uri: root, revision: FakeRepo.git(root, "rev-parse", "HEAD").strip,
      glob: "{,*,*/*,gems/*/*}.gemspec", ref: nil, submodules: false)

    checkout = checking_out_links { Fledge::GitCheckout.new(cache: File.join(@dir, "cache"), work: File.join(@dir, "work")).checkout(gem) }

    refute_includes File.read(File.join(checkout, "gems/greet/greet.gemspec")), "git ls-files", "the gem's is evaluated"
    refute File.symlink?(File.join(checkout, "theirs.gemspec")), "and one that was a link is a file"
    refute_includes File.read(File.join(checkout, "theirs.gemspec")), "as its author wrote it"
  end

  def test_a_path_gems_gemspec_is_a_file_in_its_copy
    copy = path_package("theirs", links: { "theirs.gemspec" => File.join(@outside, "theirs.gemspec") }).copy_to(File.join(@dir, "copy"))

    refute File.symlink?(File.join(copy, "theirs.gemspec"))
    assert_equal "theirs", Gem::Specification.load(File.join(copy, "theirs.gemspec")).name
  end

  # A build compiles in the folder of the extconf.rb.
  def test_a_gem_that_a_build_would_compile_outside_its_copy_is_refused
    package = path_package("greet", links: { "ext" => File.join(@outside, "ext") }, extensions: ["ext/extconf.rb"])
    error = assert_raises(Fledge::Error) { package.copy_to(File.join(@dir, "copy")) }
    assert_equal "greet 1.0's ext/extconf.rb is outside the gem, where a link leads, and a build would write there. Put the file in the gem's folder.",
      error.message

    linked = path_package("theirs", links: { "sub" => @outside }, glob: "sub/*.gemspec")
    error = assert_raises(Fledge::Error) { linked.copy_to(File.join(@dir, "other")) }
    assert_includes error.message, "theirs 1.0's sub/theirs.gemspec is outside the gem"
  end

  # Such as the folder a gem's files are unpacked in, which a build empties
  # first.
  def test_a_gem_file_whose_name_would_be_a_path_is_refused
    built = FakeGem.build(@dir, "greet")
    members = File.open(built.path, "rb") { |io| Gem::Package::TarReader.new(io).to_h { |entry| [entry.full_name, entry.read] } }
    members.delete("checksums.yaml.gz")
    members["metadata.gz"] = Zlib.gzip(Zlib.gunzip(members.fetch("metadata.gz")).sub("name: greet", "name: ../outside/greet"))
    File.open(built.path, "wb") { |io| Gem::Package::TarWriter.new(io) { |tar| members.each { |name, bytes| tar.add_file(name, 0o444) { |file| file.write(bytes) } } } }

    error = assert_raises(Fledge::Error) { Fledge::GemPackage.new(built.path) }

    assert_equal "#{built.path} says it is \"../outside/greet-1.0.0\", which can't be the name of a gem", error.message
  end

  # A phone's build takes the folders of the computer out of a library where
  # the gem's build left it.
  def test_the_folders_of_the_computer_are_hidden_in_a_file_of_the_build_alone
    theirs = File.join(@outside, "ext", "extconf.rb")
    File.binwrite(theirs, Binaries.macho(needed: ["/usr/lib/libSystem.B.dylib"], rpaths: %w[@loader_path/a /opt/b]))
    @before = files(@outside)
    File.symlink(theirs, link = File.join(@dir, "greet.bundle"))

    Fledge::HiddenFolders.new([]).hide_in_library(link)

    refute File.symlink?(link)
    assert_equal ["@loader_path/a"], Fledge::Binary.parse({ "x" => File.binread(link) }).fetch("x").rpaths
  end
end
