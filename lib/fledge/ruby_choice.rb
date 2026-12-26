# frozen_string_literal: true

module Fledge
  # The release of Outfit's rubies that a project chooses to build its apps
  # on, in place of the one its Fledge was tested with: the +repository+
  # that publishes it, and the release's number.
  class RubyChoice < Data.define(:repository, :release) # :nodoc:
    # The repositories whose rubies Fledge builds on: Outfit's builds of
    # Ruby's releases, and of its master.
    REPOSITORIES = %w[outfit-rb/builds outfit-rb/builds-dev].freeze

    # A release's number, as a project writes it.
    RELEASE = /\A\d+\.\d+\.\d+\z/

    # Where the repositories are.
    HOST = "https://github.com"

    # The release's files, below the host, a mirror, or a folder of
    # runtimes: its repository's name, and the release's tag.
    def folder
      "#{repository}/v#{release}"
    end

    # The address of the release's files on +host+.
    def url(host = HOST)
      "#{host}/#{repository}/releases/download/v#{release}"
    end

    # Where a person reads which releases there are.
    def releases
      "#{HOST}/#{repository}/releases"
    end

    # The node of fledge.kdl that makes the choice.
    def node
      %(ruby "#{repository}" release="#{release}")
    end

    def to_s
      "#{repository} #{release}"
    end
  end
end
