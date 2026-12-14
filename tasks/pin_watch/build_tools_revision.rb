# frozen_string_literal: true

class PinWatch
  # The revision of the code that built a release of an upstream such as
  # Outfit's, which a pin of runtime/sources.yml keeps beside the release's
  # files (build_tools in runtime/upstreams.yml). The ruby/spec check takes
  # from that code the list of examples that may fail on a phone, which
  # changes with the release: it moves when the release does.
  #
  # The release says which revision built it in its workflow, the
  # +uses+ line that calls the builder's workflow at a commit. A release
  # whose workflow calls the builder at no commit, or at two, has no
  # revision to take.
  #
  #   rule = PinWatch::BuildToolsRevision.from(entry)
  #   rule.workflow_url("0.3.1") # => "https://raw.githubusercontent.com/outfit-rb/builds/v0.3.1/.github/workflows/ci.yml"
  #   rule.revision(File.read("ci.yml")) # => "5bd945b210c2e27239706ec1a83933d40c86943a"
  class BuildToolsRevision < Data.define(:pin, :workflow, :uses, :archive)
    # The rule +entry+, an entry of runtime/upstreams.yml, gives; nil for
    # an upstream that gives none.
    def self.from(entry)
      rule = entry["build_tools"] or return nil

      new(pin: rule.fetch("pin"), workflow: rule.fetch("workflow"), uses: Regexp.new(rule.fetch("uses")), archive: rule.fetch("archive"))
    end

    # The URL of the workflow of the release at +version+.
    def workflow_url(version)
      workflow.gsub("{version}", version)
    end

    # The URL of the archive of +revision+'s files.
    def archive_url(revision)
      archive.gsub("{revision}", revision)
    end

    # The revision the workflow +body+, the one at +url+, calls the builder
    # at, or raises.
    def revision(body, url = "a workflow")
      found = body.scan(uses).flatten.uniq
      raise Error, "#{url} calls the builder at #{found.size} commits, not one" unless found.one?

      found.first
    end
  end
end
