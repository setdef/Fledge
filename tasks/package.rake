# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"

# Fledge is installed from its git tags and GitHub Releases, and
# publishing to RubyGems.org is done by a person, never by a rake task
# or an agent. Bundler's gem tasks define release, which
# pushes the branch and a tag to git and the gem to RubyGems.org; this
# removes all three steps and leaves a refusal, and the gemspec's
# allowed_push_host stops a hand-run gem push.
%w[release release:guard_clean release:source_control_push release:rubygem_push].each do |name|
  Rake::Task[name].clear if Rake::Task.task_defined?(name)
end
desc "Refuse: publishing to RubyGems.org is done by hand"
task :release do
  abort "❌ rake release is disabled: a person publishes to RubyGems.org by hand. Releases are git tags and GitHub Releases."
end

namespace :package do
  # The gem, built from what git tracks, installed with no network into
  # an empty GEM_HOME, and run from there with no Bundler and none of
  # the caller's Ruby environment, so nothing in the checkout can stand
  # in for a file the gem forgot to pack.
  desc "Build the gem, install it into an empty GEM_HOME, and run fledge from it"
  task :check do
    root = File.expand_path("..", __dir__)
    work = File.join(root, "tmp", "package")
    FileUtils.rm_rf(work)
    FileUtils.mkdir_p(work)

    spec = Gem::Specification.load(File.join(root, "fledge.gemspec"))
    stray = spec.files.grep(%r{\A(?:test|tasks|docs?|examples|\.github)/})
    abort "❌ The gem packs development files: #{stray.join(', ')}" if stray.any?

    # The gems the gemspec depends on, and those they depend on, at any depth, as
    # Gemfile.lock locks them: gem install --local takes each from the
    # .gem file Bundler installed it from, copied into the folder it
    # installs from, so the install needs no network and finds no other
    # gem.
    locked = Bundler.definition.specs.to_h { |locked_spec| [locked_spec.name, locked_spec] }
    needed = [] # every gem the gem needs, at any depth
    pending = spec.runtime_dependencies.map(&:name)
    until pending.empty?
      name = pending.shift
      next if needed.include?(name)

      needed << name
      pending.concat(locked.fetch(name).runtime_dependencies.map(&:name))
    end
    needed.each { |name| FileUtils.cp(locked.fetch(name).cache_file, work) }

    # gem build runs in the empty GEM_HOME too. Every gem command loads
    # the RubyGems plugins of the gem folders it can see, and Bundler
    # 4.0.20 rewrites a gem's plugin for whatever version of it Bundler
    # installs last, even an older one (Bundler::RubyGemsGemInstaller
    # #generate_plugins, where RubyGems' own Gem::Installer keeps the
    # newest): a Ruby with RDoc 8.1.0 and, from another project's bundle,
    # 7.2.0 loads 7.2.0's plugin, which loads 8.1.0's files over its own
    # and warns of every constant it defines again.
    Bundler.with_unbundled_env do
      home = File.join(work, "home")
      env = {
        "GEM_HOME" => home,
        "GEM_PATH" => home,
        "RUBYLIB" => nil,
        "RUBYOPT" => nil,
        "BUNDLE_GEMFILE" => nil,
      }
      sh env, "gem", "build", File.join(root, "fledge.gemspec"), "--output", File.join(work, "fledge.gem"), chdir: root
      sh env, "gem", "install", "--local", "--no-document", "--install-dir", home, File.join(work, "fledge.gem"), chdir: work

      exe = File.join(home, "bin", "fledge")
      out, err, status = Open3.capture3(env, RbConfig.ruby, exe, "--version", chdir: work)
      expected = "fledge #{spec.version}\n"
      unless status.success? && out == expected && err.empty?
        abort "❌ The installed fledge printed #{out.inspect} and #{err.inspect}, exit #{status.exitstatus}; " \
          "expected #{expected.inspect}"
      end

      help, err, status = Open3.capture3(env, RbConfig.ruby, exe, "--help", chdir: work)
      unless status.success? && help.include?("fledge - Ship a Ruby app") && err.empty?
        abort "❌ The installed fledge --help printed #{help.inspect} and #{err.inspect}, exit #{status.exitstatus}"
      end
    end

    puts "✅ The built gem installs into an empty GEM_HOME and its fledge runs"
  end
end
