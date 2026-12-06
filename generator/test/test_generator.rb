# frozen_string_literal: true

require_relative "test_helper"
require "tmpdir"
require "stringio"

class GeneratorTest < Minitest::Test
  include TestHelper

  def test_output_is_deterministic
    first = generate(fixture_spec("mini30.yaml")).first(2)
    second = generate(fixture_spec("mini30.yaml")).first(2)
    assert_equal first, second
    refute_match(/\b20\d\d-\d\d-\d\d[T ]\d\d:\d\d/, first.join)
  end

  def test_json_and_yaml_inputs_give_the_same_units
    yaml = File.read(File.join(FIXTURES, "mini30.yaml"))
    as_json = JSON.generate(YAML.safe_load(yaml))
    a = generate(OpenApiPascal::Spec.from_text(yaml, yaml: true)).first(2)
    b = generate(OpenApiPascal::Spec.from_text(as_json)).first(2)
    assert_equal a, b
  end

  def test_header_comment_option
    models, api, = generate(fixture_spec("mini30.yaml"), header_comment: "Copyright Acme\nMIT licensed")
    [models, api].each do |source|
      assert_has source.lines.first(5).join, "// Copyright Acme\n// MIT licensed\n"
    end
  end

  def test_unit_prefix_names_the_units_and_version_constant
    models, api, = generate(fixture_spec("mini30.yaml"), unit_prefix: "Acme.Shop")
    assert_has models, "unit Acme.Shop.Models;"
    assert_has api, "unit Acme.Shop.Api.Pets;"
    assert_has models, "AcmeShopApiVersion = '1.2.3';"
    assert_has api, "TAcmeShopPetsApi = class"
  end

  def test_invalid_prefixes_are_rejected
    assert_raises(OpenApiPascal::Error) { generate(fixture_spec("mini30.yaml"), unit_prefix: "1bad") }
    assert_raises(OpenApiPascal::Error) { generate(fixture_spec("mini30.yaml"), class_prefix: "T B") }
  end

  def test_long_enum_values_are_wrapped_into_short_literals
    spec = doc_with("Holder" => { "type" => "object", "properties" => {
      "kind" => { "type" => "string", "enum" => ["a" * 3000, "b"] }
    } })
    models, = generate(spec)
    assert_operator models.lines.map(&:length).max, :<, 300
    assert_equal "a" * 3000, models[/^  HolderKindTexts: array\[THolderKind\] of string = \((.*?)\);\n/m, 1].scan(/'(a+)'/).join
  end

  def test_unicode_enum_values_stay_ascii
    spec = doc_with("Holder" => { "type" => "object", "properties" => {
      "city" => { "type" => "string", "enum" => ["Z\u00fcrich"] }
    } })
    models, = generate(spec)
    assert_has models, "'Z' + WideChar(252) + 'rich'"
    assert models.ascii_only?
  end

  def test_non_ascii_descriptions_do_not_break_comments
    spec = doc_with("Holder" => { "type" => "object", "description" => "Caf\u00e9 {note} (*x*)",
                                  "properties" => { "a" => { "type" => "string" } } })
    models, = generate(spec)
    assert models.ascii_only?
  end

  def test_missing_ref_is_a_clear_error
    spec = doc_with("A" => { "type" => "object", "properties" => { "b" => { "$ref" => "#/components/schemas/Nope" } } })
    error = assert_raises(OpenApiPascal::Error) { generate(spec) }
    assert_match(/Nope/, error.message)
  end

  def test_external_refs_are_rejected
    spec = doc_with("A" => { "type" => "object", "properties" => { "b" => { "$ref" => "other.json#/X" } } })
    assert_raises(OpenApiPascal::Error) { generate(spec) }
  end

  def test_not_an_openapi_document
    assert_raises(OpenApiPascal::Error) { OpenApiPascal::Spec.new("swagger" => "2.0") }
  end

  def test_cli_writes_both_units
    Dir.mktmpdir do |dir|
      out = StringIO.new
      err = StringIO.new
      status = OpenApiPascal::CLI.run(
        ["--input", File.join(FIXTURES, "mini30.yaml"), "--output", File.join(dir, "gen"),
         "--unit-prefix", "Demo", "--class-prefix", "T", "--header-comment", "Hello"],
        out: out, err: err
      )
      assert_equal 0, status, err.string
      assert_equal %w[Demo.Api.ErpSandbox.pas Demo.Api.Pets.pas Demo.Models.pas], Dir.children(File.join(dir, "gen")).sort
      assert_match(/skipped PUT \/pets\/\{pet_id\}\/photo/, err.string)
    end
  end

  def test_cli_reports_missing_options_and_files
    err = StringIO.new
    assert_equal 2, OpenApiPascal::CLI.run(["--input", "x.json"], out: StringIO.new, err: err)
    assert_match(/--output/, err.string)
    err = StringIO.new
    status = OpenApiPascal::CLI.run(%w[--input /nonexistent.json --output /tmp/x --unit-prefix A], out: StringIO.new, err: err)
    assert_equal 1, status
  end

  def test_exe_runs
    exe = File.expand_path("../exe/openapi-pascal", __dir__)
    Dir.mktmpdir do |dir|
      ok = system(RbConfig.ruby, exe, "--input", File.join(FIXTURES, "unions31.json"), "--output", dir,
                  "--unit-prefix", "Shapes", out: File::NULL, err: File::NULL)
      assert ok
      assert File.exist?(File.join(dir, "Shapes.Models.pas"))
    end
  end

  def test_generated_files_have_no_trailing_whitespace_or_tabs
    models, api, = generate(fixture_spec("mini30.yaml"))
    [models, api].each do |source|
      refute_match(/[ \t]+$/, source)
      refute_match(/\t/, source)
      assert source.end_with?("end.\n")
    end
  end

  def test_generated_code_avoids_forbidden_constructs
    models, api, = generate(fixture_spec("unions31.json"))
    [models, api].each do |source|
      # the only System.* names are the scoped RTL units of the uses clause
      code = source.sub(/^uses\n.*?;\n/m, "")
      refute_match(/System\.|\bgeneric\b|\bspecialize\b|\bprocedure\(|\breference to\b|\bhelper for\b|\[weak\]/, code)
      refute_match(/\bfunction\(|\bvar \w+ :=|\[[A-Za-z]+\]\s*$/, code)
    end
  end
end
