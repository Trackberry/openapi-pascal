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
    RTL_NAMESPACES = %w[System Data Winapi Vcl Fmx Soap Xml Web Datasnap Generics Posix Macapi Ios Androidapi
                        Bde Dbx Fmxdesign Ide Vclx].freeze
    # The units of the runtime, which are the only OpenApi.* names the generator and the copy rename.
    UNIT_NAMES = /\bOpenApi\.(?:Json|Types|Client|Hash|Http(?:\.(?:WinHttp|FpHttp|NetHttp))?)\b/

    module_function

    def check_namespace!(namespace)
      segments = namespace.to_s.split(".")
      if namespace.to_s.match?(NAMESPACE) && segments.none? { |s| Naming.keyword?(s) } &&
         !RTL_NAMESPACES.any? { |n| n.casecmp?(segments.first) }
        return
      end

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
