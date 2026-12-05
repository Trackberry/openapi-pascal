# frozen_string_literal: true

require "minitest/autorun"
require "json"
require_relative "../lib/openapi_pascal"

module TestHelper
  # Like assert_includes, but without dumping a whole unit on failure.
  def assert_has(source, snippet, message = nil)
    assert source.include?(snippet), message || "expected generated code to include: #{snippet.inspect}"
  end

  def refute_has(source, snippet, message = nil)
    refute source.include?(snippet), message || "expected generated code not to include: #{snippet.inspect}"
  end

  FIXTURES = File.expand_path("fixtures", __dir__)

  def fixture_spec(name)
    OpenApiPascal::Spec.load_file(File.join(FIXTURES, name))
  end

  # Generates both units for a spec and returns [models, api, generator].
  def generate(spec, unit_prefix: "Demo", **options)
    spec = OpenApiPascal::Spec.new(spec) if spec.is_a?(Hash)
    gen = OpenApiPascal::Generator.new(spec, unit_prefix: unit_prefix, **options)
    files = gen.generate
    [files.fetch("#{unit_prefix}.Models.pas"), files.fetch("#{unit_prefix}.Api.pas"), gen]
  end

  # A minimal 3.1 document with the given component schemas.
  def doc_with(schemas = nil, paths: {}, **named)
    schemas ||= named
    { "openapi" => "3.1.0", "info" => { "title" => "T", "version" => "1" }, "paths" => paths,
      "components" => { "schemas" => schemas } }
  end

  # The text of one class declaration, from "TName = class" to its "end;".
  def class_decl(source, name)
    source[/^  #{Regexp.escape(name)} = class\(.*?^  end;/m] or flunk("no declaration of #{name}")
  end

  def method_impl(source, header)
    source[/^#{Regexp.escape(header)}.*?^end;/m] or flunk("no implementation of #{header}")
  end
end
