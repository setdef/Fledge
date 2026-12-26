# frozen_string_literal: true

# The code that docs/how-to/phones.md gives a gem's author, by which an
# extconf.rb and C code learn which phone they compile for, so that the tests
# run what an author copies.
module DocumentedPhone
  PAGE = File.expand_path("../../docs/how-to/phones.md", __dir__)
  SECTION = "### A gem that needs to know the phone\n"

  # The extconf.rb's, which leaves its answer in +phone+.
  def self.ruby = snippet("ruby")

  # The C code's, which defines +PHONE+.
  def self.c = snippet("c")

  private_class_method def self.snippet(language)
    section = File.read(PAGE).split(SECTION, 2).fetch(1).split(/^##/, 2).first
    section[/^```#{language}\n(.*?)^```$/m, 1] or raise "#{PAGE} gives no #{language} under #{SECTION}"
  end
end
