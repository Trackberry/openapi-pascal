# frozen_string_literal: true

require "fileutils"

module OpenApiPascal
  # The Pascal runtime (runtime/*.pas) under a namespace of the user's choice. The units ship as
  # OpenApi.Json, OpenApi.Types, ...; a project that links two SDKs, or another library with
  # OpenApi.* units, can give each its own copy (Trackberry.Runtime.Json, ...) and generate the
  # code against it with --runtime-namespace.
  module Runtime
    SOURCE = File.expand_path("../../../runtime", __dir__)
    NAMESPACE = /\A[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)*\z/
    # Unit scopes of the Delphi RTL, VCL and FMX: a unit called Data.Json would hide theirs.
    # REST matters most: Delphi ships REST.Json, REST.Types and REST.Client.
    RTL_NAMESPACES = %w[System Data Winapi Vcl Fmx Soap Xml Web Datasnap Generics Posix Macapi iOSapi Androidapi
                        REST FireDAC Bde Dbx Fmxdesign Ide Vclx].freeze
    # The units of the runtime (every runtime/OpenApi.*.pas, longest first so OpenApi.Http.WinHttp wins
    # over OpenApi.Http), which are the only OpenApi.* names the generator and the copy rename.
    RUNTIME_UNITS = Dir.children(SOURCE).grep(/\AOpenApi\..*\.pas\z/).map { |f| f.delete_suffix(".pas") }
                       .sort_by { |u| [-u.length, u] }.freeze
    UNIT_NAMES = /\b(?:#{RUNTIME_UNITS.map { |u| Regexp.escape(u) }.join("|")})\b/

    module_function

    # True when +name+ is a valid unit name prefix with no reserved word and no RTL scope first.
    def valid_prefix?(name)
      segments = name.to_s.split(".")
      name.to_s.match?(NAMESPACE) && segments.none? { |s| Naming.keyword?(s) } &&
        RTL_NAMESPACES.none? { |n| n.casecmp?(segments.first) }
    end

    # True when units named +prefix+.X would be taken for (or hide) a runtime unit: OpenApi.Client.Models.
    def clashes_with_runtime?(prefix)
      RUNTIME_UNITS.any? { |u| prefix.casecmp?(u) || prefix.downcase.start_with?("#{u.downcase}.") }
    end

    def check_namespace!(namespace)
      return if valid_prefix?(namespace)

      raise Error, "--runtime-namespace must be a Pascal unit name prefix such as Trackberry.Runtime " \
                   "(no reserved words, and not one of the RTL scopes #{RTL_NAMESPACES.first(8).join(', ')}, ...)"
    end

    # Replaces the unit names OpenApi.X by NAMESPACE.X in generated code, outside string literals
    # and comments (a description may mention OpenApi.Anything).
    def rename_references(source, namespace)
      return source if namespace == Q::DEFAULT_NAMESPACE

      # only the runtime's own units: a user unit may start with OpenApi. too (--unit-prefix OpenApi.Pets)
      source.gsub(%r{'(?:[^'\n]|'')*'|//[^\n]*|#{UNIT_NAMES.source}}) do |token|
        token.match?(/\A#{UNIT_NAMES.source}\z/) ? token.sub("OpenApi.", "#{namespace}.") : token
      end
    end

    # Copies the runtime units into +output_dir+ under +namespace+: the file names, the unit lines,
    # every reference between units and the unit names in comments and messages are renamed.
    # Returns the file names.
    def copy(namespace, output_dir, source: SOURCE)
      check_namespace!(namespace)
      if File.expand_path(output_dir) == File.expand_path(source)
        raise Error, "--output must not be the runtime directory itself (#{source}): the copy would overwrite it"
      end

      files = Dir.children(source).grep(/\AOpenApi\..*\.pas\z/).sort
      raise Error, "no runtime units found in #{source}" if files.empty?

      FileUtils.mkdir_p(output_dir)
      files.map do |name|
        target = name.sub(/\AOpenApi\./, "#{namespace}.")
        text = File.read(File.join(source, name), encoding: "BINARY").gsub(UNIT_NAMES) { |m| m.sub("OpenApi.", "#{namespace}.") }
        File.binwrite(File.join(output_dir, target), text)
        target
      end
    end
  end
end
