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

    module_function

    def check_namespace!(namespace)
      return if namespace.to_s.match?(NAMESPACE)

      raise Error, "--runtime-namespace must be a Pascal unit name prefix such as Trackberry.Runtime"
    end

    # Replaces the unit names OpenApi.X by NAMESPACE.X in generated code, outside string literals
    # and comments (a description may mention OpenApi.Anything).
    def rename_references(source, namespace)
      return source if namespace == Q::DEFAULT_NAMESPACE

      source.gsub(%r{'(?:[^'\n]|'')*'|//[^\n]*|\bOpenApi\.}) do |token|
        token == "OpenApi." ? "#{namespace}." : token
      end
    end

    # Copies the runtime units into +output_dir+ under +namespace+: the file names, the unit lines,
    # every reference between units and the unit names in comments and messages are renamed.
    # Returns the file names.
    def copy(namespace, output_dir, source: SOURCE)
      check_namespace!(namespace)
      files = Dir.children(source).grep(/\AOpenApi\..*\.pas\z/).sort
      raise Error, "no runtime units found in #{source}" if files.empty?

      FileUtils.mkdir_p(output_dir)
      files.map do |name|
        target = name.sub(/\AOpenApi\./, "#{namespace}.")
        text = File.read(File.join(source, name), encoding: "BINARY").gsub(/\bOpenApi\./n, "#{namespace}.")
        File.binwrite(File.join(output_dir, target), text)
        target
      end
    end
  end
end
