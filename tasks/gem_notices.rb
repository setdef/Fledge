# frozen_string_literal: true

require "fileutils"

# The licenses of the gems in Fledge's app whose .gem file holds none,
# though its license asks for its text in every copy. Each is a copy of
# the text in the gem's repository, in a folder named for the gem and its
# version, so that a move of the gem asks for it again
# (test/gem_notices_test.rb). fledge build takes the gems from their
# .gem files, so nothing else puts the text in the app, or in the Fledge
# that build-tools copies from it (Fledge::Assembly::FledgeTool).
module GemNotices
  STORED = File.expand_path("gem_notices", __dir__)

  # The names of a license at a gem's top, or of a folder of them.
  LICENSE = /\A(?:licen[sc]es?|copying|bsdl|unlicense)(?:\W.*)?\z/i

  # Whether +gem+, a specification, has a license, in its folder or here.
  def self.licensed?(gem)
    Dir.children(gem.full_gem_path).grep(LICENSE).any? || File.directory?(stored(gem))
  end

  # Copies the licenses kept here for +gems+ into the notices folder of
  # +project+, and lists them in its NOTICES.txt, which
  # ExtensionNotices wrote.
  def self.write(project, gems:)
    gems.select { |gem| File.directory?(stored(gem)) }.each do |gem|
      texts = File.join("notices", "#{gem.name}-#{gem.version}")
      FileUtils.cp_r(stored(gem), File.join(project, texts))
      File.write(File.join(project, "NOTICES.txt"), entry(gem, texts), mode: "a")
    end
  end

  def self.stored(gem) = File.join(STORED, "#{gem.name}-#{gem.version}")

  private_class_method def self.entry(gem, texts)
    found = Dir.children(stored(gem)).sort.map { |text| "License text: #{texts}/#{text}" }
    lines = ["License: #{gem.licenses.join(' OR ')}", "Source: #{gem.homepage}", "The gem's package has no copy of its license.", *found]
    "\nThe gem #{gem.name} #{gem.version}\n#{lines.map { |line| "  #{line}\n" }.join}"
  end
end
