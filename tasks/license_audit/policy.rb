# frozen_string_literal: true

class LicenseAudit
  # Judges each component a tree ships by Outfit's licensing rulings
  # (Fledge::LicensePolicy, ADR 111), and by the runtime it is in.
  #
  # A license Outfit rules "both" is allowed in either runtime, and one it
  # rules "opt-in only" in an opt-in runtime alone. A license Outfit has no
  # ruling on is allowed in none, since Fledge makes no rulings of its own.
  # The exception is a tool that only makes an app (the map's tool_only),
  # which a default runtime may hold, since no default app contains it.
  #
  # A component under an "opt-in only" license is also refused unless its
  # source is in the runtime or Fledge publishes it, which the licenses
  # ask for in different ways: the file itself is the source of an
  # unmodified file, the Common Public License asks that a binary say where
  # its source is, and the LGPL asks for the source of the library and of
  # each program it is linked into, so that a recipient can link the
  # program again with another copy of the library (LGPL-2.1, section
  # 6(a)). That source itself, which the runtime carries in
  # notices/sources/, is judged by its own license, since carrying source
  # asks nothing of the app.
  class Policy
    # A policy that reads source pins from +sources+ (runtime/sources.yml)
    # and reports each violation to +violate+, with its rule, path, and
    # message.
    def initialize(sources, violate)
      @sources = sources
      @violate = violate
    end

    # Reports each way +component+, which +report+ found in the tree,
    # breaks the policy.
    def check(component, report)
      where = (report.owned(component) + report.embedded_in(component)).first.to_s
      ruling = LicenseAudit.ruling(component.license)
      return @violate.call("policy", where, "#{component.id} is #{component.license}, which Outfit has no ruling on, and Fledge adds nothing under such a license") unless ruling
      return check_default_only(component, where) if ruling == :opt_in_only && !report.opt_in && !component.tool_only

      return check_source(component, report, where) if component.kind == "source"

      check_opt_in_only(component, report, where) if ruling == :opt_in_only
    end

    # A default runtime holds nothing Outfit rules "opt-in only": its
    # app contains whatever the runtime does.
    private def check_default_only(component, where)
      @violate.call("policy", where, "#{component.id} is #{component.license}, which Outfit rules opt-in only, and this is a default runtime")
    end

    # A component Outfit rules "opt-in only" in an opt-in runtime, or a
    # tool in a default one: its source must be where its license asks.
    private def check_opt_in_only(component, report, where)
      return if component.kind == "files" || component.gem_dir

      return @violate.call("policy", where, "#{component.id} is #{component.license}, which asks for its source, and needs a source pin in runtime/sources.yml or a folder of it in the runtime") unless sourced?(component, report)

      report.embedded_in(component).each do |path|
        owner = report.owners[path]
        next if component.source_in_runtime.any? || (owner && published?(owner))

        @violate.call("policy", path, "#{component.id} is #{component.license}, linked into a file whose own source is neither in the runtime nor published by Fledge")
      end
    end

    # Whether +component+'s source is published, or is in every folder of
    # the runtime it names (source_in_runtime), each holding a file.
    private def sourced?(component, report)
      return true if published?(component)

      folders = component.source_in_runtime
      folders.any? && folders.all? { |folder| Dir.glob(File.join(report.tree, folder, "**", "*")).any? { |path| File.file?(path) } }
    end

    # A component's source, carried so that the app passes it on with the
    # component's object code (LGPL-2.1, section 6(a)): its license is the
    # component's, which asks nothing of the app for carrying it, but it
    # must be the source of a pin Fledge publishes, or Fledge's own
    # (own_source), and lie in the runtime's notices/sources/,
    # where no program loads it.
    private def check_source(component, report, where)
      @violate.call("policy", where, "#{component.id} is the source of nothing runtime/sources.yml pins") unless published?(component) || component.own_source
      report.owned(component).each do |path|
        next if path.start_with?("#{SourceBundle::FOLDER}/") && !report.binaries.key?(path)

        @violate.call("policy", path, "#{component.id} is source, so this file must be a file of #{SourceBundle::FOLDER}/ that is not compiled code")
      end
    end

    # Whether Fledge publishes +component+'s source beside the runtime.
    def published?(component)
      @sources.key?(component.source.to_s)
    end
  end
end
