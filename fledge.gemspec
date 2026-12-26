# frozen_string_literal: true

Gem::Specification.new do |spec|
  spec.name = "fledge"
  # Read, not required: fledge build evaluates the gemspec of whatever
  # fledge a project locks in its own process, and requiring this
  # checkout's version.rb there would redefine the running Fledge's
  # VERSION, which names the runtimes it fetches.
  spec.version = File.read(File.expand_path("lib/fledge/version.rb", __dir__))[/^\s*VERSION = "([^"]+)"/, 1]
  spec.authors = ["Kerrick Long"]
  spec.email = ["kerrick@setdef.com"]

  spec.summary = "Ship a Ruby app to people who don't use Ruby."
  spec.description = File.read(File.expand_path("README.rdoc", __dir__))
  spec.homepage = "https://github.com/setdef/Fledge"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 4.1.0.a"
  spec.required_rubygems_version = ">= 3.3.11"

  # Releases are tags and GitHub Releases, and a
  # person publishes to RubyGems.org by hand. This host keeps a stray gem
  # push from publishing the gem.
  spec.metadata["allowed_push_host"] = "https://fledge.invalid"
  spec.metadata["rubygems_mfa_required"] = "true"
  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/trunk/CHANGELOG.md"

  # Listing paths keeps development files (plans, tasks, tests, tool
  # configuration) out without a deny list that every new file has to
  # remember. The one page of docs/ is the command line's usage spec,
  # which fledge reads when it runs, and people and tools read where it is.
  packaged = %w[
    exe
    lib
    sig
    README.rdoc
    CHANGELOG.md
    LICENSE
    LICENSES
    docs/reference/fledge.usage.kdl
  ]
  spec.files = IO.popen(["git", "ls-files", "-z", "--", *packaged], chdir: __dir__, err: IO::NULL) do |ls|
    ls.readlines("\x0", chomp: true)
  end
  # Reads fledge.kdl, which is KDL 2 (Fledge::Config::Document). No gem
  # server holds it: Gemfile takes it from a tag of Ferro's repository.
  spec.add_dependency "ferro-kdl", "~> 0.6"
  # Reads the command line, and prints its help, from the usage spec
  # (Fledge::CLI::CommandLine). From a tag of Ferro's too.
  spec.add_dependency "ferro-usage_lib", "~> 0.12"
  # Calls Windows where Ruby has no call, to make a folder only the
  # developer can use (Fledge::MobileExtensions::LockedFolder): a gem of
  # Ruby's, which every runtime carries.
  spec.add_dependency "fiddle", "~> 1.1"
  # Reads ELF files, so that every computer judges them by the same code
  # (Fledge::Binary::Elf). patchelf depends on it too.
  spec.add_dependency "elftools", "~> 2.2"
  # Edits the RUNPATH of an ELF file a gem's build wrote, in pure Ruby
  # (Fledge::NativeBuild::RunPaths).
  spec.add_dependency "patchelf", "~> 1.7"
  # Writes a Mac app's Info.plist on every system (Fledge::MacBundle).
  spec.add_dependency "plist", "~> 3.7"
  # Reads and changes Mach-O files, so that every computer does by the same
  # code (Fledge::Binary::Macho, Fledge::MachoEdit).
  spec.add_dependency "ruby-macho", "~> 7.0"

  # Writes the ZIP file a wheel for PyPI is (Fledge::Packages::Wheel::Archive),
  # which Ruby's standard library can't.
  spec.add_dependency "rubyzip", "~> 3.7"

  spec.bindir = "exe"
  spec.executables = ["fledge"]
  spec.require_paths = ["lib"]
end
