# frozen_string_literal: true

require_relative "test_helper"
require "tmpdir"
require "stringio"

class RuntimeNamespaceTest < Minitest::Test
  include TestHelper

  def test_generated_code_names_the_runtime_under_the_namespace
    models, api, = generate(fixture_spec("modern31.json"), runtime_namespace: "Acme.Rt")
    [models, api].each { |src| refute_match(/OpenApi/, src) }
    assert_has models, "Acme.Rt.Json.TJsonNode"
    assert_match(/^  Acme\.Rt\.Types, Acme\.Rt\.Json;|Acme\.Rt\.Types, Acme\.Rt\.Json/, models)
    assert_has api, "Acme.Rt.Client.TApiClientBase"
  end

  def test_default_namespace_is_unchanged
    models, = generate(fixture_spec("modern31.json"))
    assert_has models, "OpenApi.Json.TJsonNode"
  end

  def test_first_identifier_of_the_namespace_is_reserved_for_members
    spec = doc_with("Thing" => { "type" => "object", "properties" => { "Acme" => { "type" => "string" },
                                                                        "OpenApi" => { "type" => "string" } } })
    models, = generate(spec, runtime_namespace: "Acme.Rt")
    assert_has class_decl(models, "TThing"), "property Acme_: string"
    assert_has class_decl(models, "TThing"), "property OpenApi: string"
  end

  def test_references_in_strings_and_comments_are_left_alone
    src = "// see OpenApi.Json\nx := 'OpenApi.Json';\ny := OpenApi.Json.Foo;\n"
    out = OpenApiPascal::Runtime.rename_references(src, "Acme.Rt")
    assert_equal "// see OpenApi.Json\nx := 'OpenApi.Json';\ny := Acme.Rt.Json.Foo;\n", out
  end

  def test_namespace_must_be_a_unit_name_prefix
    assert_raises(OpenApiPascal::Error) { OpenApiPascal::Generator.new(fixture_spec("mini30.yaml"), unit_prefix: "M", runtime_namespace: "Bad-Name") }
  end

  def test_runtime_copy_renames_files_and_references
    Dir.mktmpdir do |dir|
      names = OpenApiPascal::Runtime.copy("Acme.Rt", dir)
      assert_includes names, "Acme.Rt.Http.WinHttp.pas"
      assert_equal names.sort, Dir.children(dir).sort
      client = File.read(File.join(dir, "Acme.Rt.Client.pas"))
      assert_match(/^unit Acme\.Rt\.Client;/, client)
      assert_match(/Acme\.Rt\.Types, Acme\.Rt\.Json, Acme\.Rt\.Http;/, client)
      refute_match(/OpenApi/, client)
    end
  end

  def test_cli_runtime_subcommand
    Dir.mktmpdir do |dir|
      out = StringIO.new
      assert_equal 0, OpenApiPascal::CLI.run(["runtime", "--namespace", "Acme.Rt", "--output", dir], out: out, err: StringIO.new)
      assert_includes out.string, File.join(dir, "Acme.Rt.Json.pas")
      assert_equal 2, OpenApiPascal::CLI.run(["runtime"], out: StringIO.new, err: StringIO.new)
    end
  end
end
