# frozen_string_literal: true

class LicenseAudit
  # Judges each component a tree ships by Fledge's license policy
  # (Fledge::LicensePolicy): a notice-only license anywhere, a
  # file-level one only for unmodified files, and an LGPL one linked into
  # another component that is not Fledge's own and whose source Fledge
  # publishes beside the LGPL library's (the AppImage runtime and its
  # libfuse), so whoever receives an app can rebuild that component with
  # another copy of the library (LGPL-2.1, section 6(a)). An LGPL library
  # is never allowed linked into the program an app's developer ships as
  # their own, the launcher. A license that asks only that a binary say
  # where its source is (CPL-1.0, NSIS's LZMA module's) is allowed when
  # Fledge publishes the component's source. That source itself, which
  # the runtime carries in notices/sources/, is allowed under its own
  # license, since carrying source asks nothing of the app.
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
      return check_source(component, report, where) if component.kind == "source"

      category = LicenseAudit.category(component.license)
      case category
      when :notice_only then nil
      when :file_level
        return if component.kind == "files"

        @violate.call("policy", where, "#{component.id} is #{component.license}, allowed only for unmodified files, but ships as #{component.kind}")
      when :source_offer
        return if published?(component)

        @violate.call("policy", where, "#{component.id} is #{component.license}, which asks for its source, and needs a source pin in runtime/sources.yml")
      when :shared_library
        check_linked(component, report, where)
      else
        @violate.call("policy", where, "#{component.id} is #{component.license}, which the policy does not allow in an app")
      end
    end

    # An LGPL library linked into other files: each must be owned by a
    # component whose own source Fledge publishes and which is not
    # Fledge's, and the library's source must be published too.
    private def check_linked(component, report, where)
      if report.embedded_in(component).empty?
        return @violate.call("policy", where, "#{component.id} is #{component.license}, allowed only linked into a component whose source Fledge publishes, but it is linked into none")
      end

      @violate.call("policy", where, "#{component.id} is #{component.license} and needs a source pin in runtime/sources.yml") unless published?(component)
      report.embedded_in(component).each do |path|
        owner = report.owners[path]
        next if owner && !owner.first_party && published?(owner)

        @violate.call("policy", path, "#{component.id} is #{component.license}, linked into a file whose own source Fledge does not publish")
      end
    end

    # A component's source, carried so that the app passes it on with the
    # component's object code (LGPL-2.1, section 6(a)): its license is the
    # component's, which asks nothing of the app for carrying it, but it
    # must be the source of a pin Fledge publishes, and lie in the
    # runtime's notices/sources/, where no program loads it.
    private def check_source(component, report, where)
      @violate.call("policy", where, "#{component.id} is the source of nothing runtime/sources.yml pins") unless published?(component)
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
