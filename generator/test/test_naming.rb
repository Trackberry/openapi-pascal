# frozen_string_literal: true

require_relative "test_helper"

class NamingTest < Minitest::Test
  include OpenApiPascal

  def test_pascal_case_from_common_styles
    assert_equal "InTransit", Naming.pascal("in_transit")
    assert_equal "RouteSegments", Naming.pascal("routeSegments")
    assert_equal "TrackberryVersion", Naming.pascal("Trackberry-Version")
    assert_equal "ErpSandbox", Naming.pascal("ERP sandbox")
    assert_equal "EmailsAndClaimPacks", Naming.pascal("Emails and claim packs")
    assert_equal "ListShipments", Naming.pascal("list_shipments")
    assert_equal "HttpServer", Naming.pascal("HTTPServer")
    assert_equal "Co2Tonnes", Naming.pascal("co2_tonnes")
  end

  def test_leading_digit_gets_a_prefix
    assert_equal "N2fa", Naming.pascal("2fa")
    assert_equal "N20261001", Naming.pascal("2026-10-01")
  end

  def test_empty_input_still_yields_an_identifier
    assert_equal "Unnamed", Naming.pascal("---")
  end

  def test_scope_suffixes_reserved_words_and_tobject_members
    scope = Naming::Scope.new(members: true)
    assert_equal "Type_", scope.claim("Type")
    assert_equal "Object_", scope.claim("Object")
    assert_equal "End_", scope.claim("End")
    assert_equal "ClassName_", scope.claim("ClassName")
    assert_equal "Free_", scope.claim("Free")
    assert_equal "Hash_", scope.claim("Hash")
    assert_equal "Equals_", scope.claim("Equals")
    assert_equal "ToString_", scope.claim("ToString")
    assert_equal "Name", scope.claim("Name")
  end

  def test_scope_caps_identifier_length_and_stays_unique
    scope = Naming::Scope.new
    first = scope.claim("A" * 500)
    second = scope.claim("A" * 500)
    assert_equal 120, first.length
    refute_equal first.downcase, second.downcase
    assert_operator second.length, :<, 255
  end

  def test_scope_detects_case_insensitive_collisions
    scope = Naming::Scope.new
    assert_equal "Id", scope.claim("Id")
    assert_equal "ID2", scope.claim("ID")
    assert_equal "Id3", scope.claim("Id")
    assert scope.taken?("iD")
  end
end

class QualifiedNamesTest < Minitest::Test
  include TestHelper

  def test_schema_named_like_an_rtl_class_keeps_its_name_and_the_generated_code_does_not_qualify_rtl_names
    models, api, = generate(fixture_spec("collisions31.json"))
    assert_has models, "  TStrings = class(TObject)"
    assert_has models, "  TStream = class(TObject)"
    assert_has models, "FTags: TArray<string>;"
    assert_has models, "FPeers: TObjectList<TStrings>;"
    assert_has api, "OpenApi.Types.Int64ToText(Id)"
    # unit names differ between Delphi (System.SysUtils) and FPC (SysUtils): never written qualified
    refute_match(/\b(System\.)?(SysUtils|Classes|Contnrs|Generics\.Collections)\.(?!Collections,)\w/, models + api)
  end

  def test_schemas_named_like_the_rtl_types_the_generated_code_uses_get_another_name
    models, = generate(fixture_spec("collisions31.json"))
    assert_has models, "  TObjectList2 = class(TObject)"
    assert_has models, "  TBytes2 = class(TObject)"
    assert_has models, "FPeers: TObjectList<TObjectList2>;"
  end

  def test_members_cannot_hide_unit_qualifiers_or_helpers
    scope = OpenApiPascal::Naming::Scope.new(members: true, type_prefix: "T")
    assert_equal "OpenApi_", scope.claim("OpenApi")
    assert_equal "TBytes_", scope.claim("TBytes")
    assert_equal "SetLength_", scope.claim("SetLength")
    assert_equal "Length_", scope.claim("Length")
    assert_equal "TStrings_", scope.claim("TStrings")
    assert_equal "Tag", scope.claim("Tag")
    # the RTL units are no longer written in generated code, so their names are free
    assert_equal "IntToStr", scope.claim("IntToStr")
    assert_equal "Classes", scope.claim("Classes")
    assert_equal "SysUtils", scope.claim("SysUtils")
  end

  def test_method_parameters_cannot_hide_unit_qualifiers_or_helpers
    models, api, = generate(fixture_spec("shadow31.json"))
    assert_has models, "TThing"
    %w[Openapi_ TBytes_ Length_ SetLength_ TArray_ TObjectList_ Low_ High_ Succ_ TDateTime_ TDate_ TThing_]
      .each { |name| assert_has api, "#{name}: " }
    assert_has api, "const Classes: string"
    scope = OpenApiPascal::Naming::Scope.new(taken: %w[Result], reserved: true)
    assert_equal "OpenApi_", scope.claim("OpenApi")
    assert_equal "Tag", scope.claim("Tag")
    assert_equal "Result_", scope.claim("Result")
  end
end
