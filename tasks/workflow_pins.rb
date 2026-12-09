# frozen_string_literal: true

require "yaml"
require_relative "github_api"

# The pins of the actions and reusable workflows that Fledge's workflows
# run, kept so that none names anything but a commit.
#
# GitHub resolves a +uses:+ ref only to a commit. The SHA of an
# annotated tag's own object has a commit's form, passes every offline
# check of its shape, and ends a run of CI at startup (#310, #311). Only
# GitHub can say which SHA a tag points to, and no test or gate may ask
# it. So a task asks, once, and records the answer in FILE, one
# repository's tag and commit each; the gate then reads only files and
# refuses each pin that is not the commit recorded for its repository.
# A pin written by hand fails the gate, and the task is the way to write
# one (rake workflow_pins:pin[OWNER/REPO,TAG]).
class WorkflowPins
  # The record, relative to the root: each repository's pinned tag and
  # the commit it points to.
  FILE = ".config/workflow-pins.yml"

  # The files that carry pins, as globs relative to the root.
  SOURCES = %w[.github/workflows/*.yml .github/actions/**/*.yml .config/cutter.yml].freeze

  # A pin of a step or a reusable workflow, and one of the schema URL
  # that .config/cutter.yml names. Each has the ref in the group +ref+.
  USES = %r{\buses:\s*(?<repository>[\w.-]+/[\w.-]+)(?:/[^@\s]+)?@(?<ref>[^\s#]+)}
  # The schema URL of .config/cutter.yml, which pins Cutter's repository.
  RAW = %r{raw\.githubusercontent\.com/(?<repository>[\w.-]+/[\w.-]+)/(?<ref>[^/\s]+)/}

  # One pin found in a file.
  Pin = Data.define(:path, :repository, :ref)

  # The pins under +root+, the record at FILE in it.
  def initialize(root:)
    @root = root
  end

  # What is wrong with each pin that is not the commit recorded for its
  # repository, one sentence each, with the task that fixes it.
  def problems
    pins.filter_map do |pin|
      entry = record[pin.repository]
      if entry.nil?
        "#{pin.path}: #{pin.repository}@#{pin.ref} has no record in #{FILE}; " \
          "write the pin with rake workflow_pins:pin[#{pin.repository},TAG]"
      elsif pin.ref != entry.fetch("commit")
        "#{pin.path}: #{pin.repository}@#{pin.ref} is not the commit #{FILE} records for #{pin.repository}, " \
          "#{entry.fetch('commit')} (#{entry.fetch('tag')}); a tag's own SHA is not its commit, " \
          "so write the pin with rake workflow_pins:pin[#{pin.repository},TAG]"
      end
    end
  end

  # Records the commit that the tag +tag+ of +repository+ points to, which
  # GitHub says through +github+ (a callable from a repository to
  # something that answers tag_commit, as GitHubAPI does), and moves
  # every pin of +repository+ in the files to it, with the tag in the
  # comment after a step's pin. Returns the commit. Changes nothing when
  # GitHub cannot say.
  def pin(repository, tag, github:)
    commit = github.call(repository).tag_commit(tag)
    File.write(path(FILE), record.merge(repository => { "tag" => tag, "commit" => commit }).sort.to_h.to_yaml)
    files.each { |file| rewrite(file, repository, tag, commit) }
    @record = nil
    commit
  end

  private def pins
    files.flat_map do |file|
      text = File.read(path(file))
      [USES, RAW].flat_map { |pattern| text.scan(pattern).map { |repository, ref| Pin.new(file, repository, ref) } }
    end
  end

  private def files
    SOURCES.flat_map { |pattern| Dir.glob(pattern, base: @root) }.sort
  end

  private def record
    @record ||= File.exist?(path(FILE)) ? YAML.safe_load_file(path(FILE)) : {}
  end

  private def path(relative) = File.join(@root, relative)

  private def rewrite(file, repository, tag, commit)
    name = Regexp.escape(repository)
    text = File.read(path(file))
      .gsub(%r{(\buses:\s*#{name}(?:/[^@\s]+)?@)[^\s#]+(?:[ \t]*#[^\n]*)?}) { "#{$1}#{commit} # #{tag}" }
      .gsub(%r{(raw\.githubusercontent\.com/#{name}/)[^/\s]+/}) { "#{$1}#{commit}/" }
    File.write(path(file), text)
  end
end
