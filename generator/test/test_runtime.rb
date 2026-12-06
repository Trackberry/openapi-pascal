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

  def test_namespace_rejects_reserved_words_and_rtl_scopes
    %w[System.Rt Data.Json winapi.X Vcl Fmx.Rt Soap Xml.Rt Web.Rt Datasnap.Rt Generics.X REST Rest.Rt iOSapi.Rt Acme.Label Acme.Type.Rt Begin].each do |ns|
      assert_raises(OpenApiPascal::Error, ns) { OpenApiPascal::Runtime.check_namespace!(ns) }
    end
    %w[OpenApi Acme.Rt Trackberry.Runtime Systems.Rt].each { |ns| OpenApiPascal::Runtime.check_namespace!(ns) }
  end

  def test_unit_prefix_must_not_clash_with_runtime_or_rtl
    %w[OpenApi.Client OpenApi.Json.Pets openapi.http REST.Pets System Acme.Label].each do |prefix|
      assert_raises(OpenApiPascal::Error, prefix) { OpenApiPascal::Generator.new(fixture_spec("modern31.json"), unit_prefix: prefix) }
    end
    OpenApiPascal::Generator.new(fixture_spec("modern31.json"), unit_prefix: "OpenApi.Pets")
  end

  def test_runtime_units_cover_every_runtime_file
    files = Dir.children(OpenApiPascal::Runtime::SOURCE).grep(/\.pas\z/).map { |f| f.delete_suffix(".pas") }
    assert_equal files.sort, OpenApiPascal::Runtime::RUNTIME_UNITS.sort
    Dir.mktmpdir do |dir|
      OpenApiPascal::Runtime.copy("Acme.Rt", dir).each do |name|
        text = File.read(File.join(dir, name), encoding: "BINARY")
        assert_match(/^unit Acme\.Rt\./, text, name)
        refute_match(/\bOpenApi\.(?:#{files.map { |f| Regexp.escape(f.delete_prefix("OpenApi.")) }.join("|")})\b/, text, name)
      end
    end
  end

  def test_only_the_runtimes_own_units_are_renamed
    models, = generate(fixture_spec("modern31.json"), unit_prefix: "OpenApi.Pets", runtime_namespace: "Acme.Rt")
    assert_has models, "unit OpenApi.Pets.Models;"
    assert_has models, "Acme.Rt.Json.TJsonNode"
    src = "uses OpenApi.Pets.Models, OpenApi.Http.NetHttp, OpenApi.Client;\n"
    assert_equal "uses OpenApi.Pets.Models, Acme.Rt.Http.NetHttp, Acme.Rt.Client;\n",
                 OpenApiPascal::Runtime.rename_references(src, "Acme.Rt")
  end

  def test_runtime_copy_refuses_to_overwrite_the_source_and_extra_arguments
    err = StringIO.new
    assert_equal 1, OpenApiPascal::CLI.run(["runtime", "--output", OpenApiPascal::Runtime::SOURCE], out: StringIO.new, err: err)
    assert_match(/must not be the runtime directory/, err.string)
    assert_equal 2, OpenApiPascal::CLI.run(["runtime", "--output", Dir.tmpdir, "stray"], out: StringIO.new, err: StringIO.new)
  end

  def test_spec_text_cannot_break_out_of_a_comment_line
    spec = doc_with({}, paths: { "/x" => { "put" => { "operationId" => "up", "tags" => ["T"],
      "requestBody" => { "content" => { "multipart/form-data" => { "schema" => { "type" => "object" } } } },
      "responses" => { "204" => { "description" => "ok" } } } } })
    spec["info"]["title"] = "Evil\nunit Hacked; {$I x} }"
    files = OpenApiPascal::Generator.new(OpenApiPascal::Spec.new(spec), unit_prefix: "Demo").generate
    files.each_value do |src|
      assert_match(/\A\/\/ Generated by openapi-pascal from "Evil unit Hacked; \(\$I x\) \)" 1\./, src)
      src.lines.grep(%r{\A//}).each { |l| refute_match(/[{}]/, l) }
    end
  end
end
