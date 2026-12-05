# frozen_string_literal: true

require "json"
require "yaml"
require "date"
require "uri"

module OpenApiPascal
  class Error < StandardError; end

  # An OpenAPI document with local $ref resolution.
  class Spec
    attr_reader :doc

    def self.load_file(path)
      text = File.read(path, encoding: "UTF-8")
      from_text(text, yaml: !path.match?(/\.json\z/i) && !text.lstrip.start_with?("{"))
    end

    def self.from_text(text, yaml: false)
      data = if yaml
               YAML.safe_load(text, permitted_classes: [Date, Time], aliases: true)
             else
               JSON.parse(text)
             end
      # Round trip so YAML dates and the like become plain JSON values.
      new(JSON.parse(JSON.generate(data)))
    end

    def initialize(doc)
      raise Error, "the document is not an object" unless doc.is_a?(Hash)

      @doc = doc
      version = doc["openapi"].to_s
      raise Error, "not an OpenAPI 3.x document (openapi: #{version.inspect})" unless version.start_with?("3.")
    end

    def info
      doc["info"] || {}
    end

    def paths
      doc["paths"] || {}
    end

    def components(kind)
      (doc["components"] || {})[kind] || {}
    end

    # "#/components/schemas/Shipment" -> "Shipment"
    def ref_name(ref)
      URI.decode_www_form_component(ref.to_s.split("/").last.to_s.gsub("~1", "/").gsub("~0", "~"))
    end

    # Follows a local $ref (and chains of them). Returns the target object.
    def resolve(node, limit: 32)
      seen = 0
      while node.is_a?(Hash) && node["$ref"]
        seen += 1
        raise Error, "$ref chain too deep at #{node['$ref']}" if seen > limit

        node = lookup(node["$ref"])
      end
      node
    end

    def lookup(ref)
      raise Error, "only local $ref is supported, got #{ref}" unless ref.start_with?("#/")

      target = ref[2..].split("/").map { |t| URI.decode_www_form_component(t).gsub("~1", "/").gsub("~0", "~") }
                       .reduce(doc) do |memo, key|
        memo = memo.is_a?(Array) ? memo[key.to_i] : (memo.is_a?(Hash) ? memo[key] : nil)
        raise Error, "unresolved $ref #{ref}" if memo.nil?

        memo
      end
      target
    end
  end
end
