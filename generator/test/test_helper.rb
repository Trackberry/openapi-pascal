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

  # Trackberry's public API description (version 2026-10-01), committed so the tests need no network:
  # a large real-world 3.1 document with null unions, oneOf with discriminators and allOf.
  # TRACKBERRY_OPENAPI points the tests at another copy (for example a newer one).
  TRACKBERRY_SPEC = ENV.fetch("TRACKBERRY_OPENAPI", File.join(FIXTURES, "trackberry-2026-10-01.json"))

  def fixture_spec(name)
    OpenApiPascal::Spec.load_file(File.join(FIXTURES, name))
  end

  # Generates the units for a spec and returns [models, api (all tag units joined), generator].
  def generate(spec, unit_prefix: "Demo", **options)
    spec = OpenApiPascal::Spec.new(spec) if spec.is_a?(Hash)
    gen = OpenApiPascal::Generator.new(spec, unit_prefix: unit_prefix, **options)
    files = gen.generate
    # the API text is every tag unit, in file name order (most tests look for a declaration, not a unit)
    api = files.reject { |name, _| name == "#{unit_prefix}.Models.pas" }.sort.map(&:last).join("\n")
    [files.fetch("#{unit_prefix}.Models.pas"), api, gen]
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
    # the implementation, not an interface declaration of the same name: it is followed by var/begin
    source[/^#{Regexp.escape(header)}[^\n]*\n(?: {2,}[^\n]*\n)*(?:var|begin|const)\n.*?^end;/m] or
      flunk("no implementation of #{header}")
  end
end
