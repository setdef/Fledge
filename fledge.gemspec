# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

Gem::Specification.new do |spec|
  spec.name = "fledge"
  # Read, not required: fledge build evaluates the gemspec of whatever
  # fledge a project locks in its own process, and requiring this
  # checkout's version.rb there would redefine the running Fledge's
  # VERSION, which names the runtimes it fetches.
  spec.version = File.read(File.expand_path("lib/fledge/version.rb", __dir__))[/^\s*VERSION = "([^"]+)"/, 1]
  spec.authors = ["Kerrick Long"]
  spec.email = ["kerrick@setdef.com"]

  spec.summary = "Ship a Ruby app to people who don't have Ruby."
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
  # remember.
  packaged = %w[
    exe
    lib
    sig
    README.rdoc
    CHANGELOG.md
    LICENSE
    LICENSES
  ]
  spec.files = IO.popen(["git", "ls-files", "-z", "--", *packaged], chdir: __dir__, err: IO::NULL) do |ls|
    ls.readlines("\x0", chomp: true)
  end
  # Reads fledge.kdl, which is KDL 2 (Fledge::Config::Document), through the
  # gem's public interface: KDL.parse, and KDL::Tokenizer, which the
  # reader uses to work around three faults of 2.2.0.
  spec.add_dependency "kdl", "~> 2.2"

  spec.bindir = "exe"
  spec.executables = ["fledge"]
  spec.require_paths = ["lib"]
end
