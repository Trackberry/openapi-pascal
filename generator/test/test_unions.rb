# frozen_string_literal: true

require_relative "test_helper"

class UnionsTest < Minitest::Test
  include TestHelper

  def setup
    @models, @api, @gen = generate(fixture_spec("unions31.json"))
  end

  def test_discriminator_mapping_makes_base_class_and_subclasses
    assert_has @models, "  TCircleOrSquare = class(TObject)"
    assert_has @models, "  TCircle = class(TCircleOrSquare)"
    assert_has @models, "  TSquare = class(TCircleOrSquare)"
    assert_has class_decl(@models, "TCircleOrSquare"), "function ToJson: OpenApi.Json.TJsonNode; virtual;"
    assert_has class_decl(@models, "TCircle"), "function ToJson: OpenApi.Json.TJsonNode; override;"
    assert_has class_decl(@models, "TCircle"), "class function FromJson(ANode: OpenApi.Json.TJsonNode): TCircle; reintroduce;"
  end

  def test_base_class_fromjson_dispatches_on_mapping_values
    from = method_impl(@models, "class function TCircleOrSquare.FromJson")
    assert_has from, "V := ANode.Find('kind');"
    assert_has from, "if V.AsString = 'round' then"
    assert_has from, "Result := TCircle.FromJson(ANode);"
    assert_has from, "if V.AsString = 'boxy' then"
    assert_has from, "Result := TSquare.FromJson(ANode);"
    assert_has from, "Result := TCircleOrSquare.Create;"
  end

  def test_lists_of_union_hold_the_base_class
    assert_has @models, "property Shapes: TCircleOrSquareList read"
    assert_has class_decl(@models, "TCircleOrSquareList"), "Items[AIndex: Integer]: TCircleOrSquare"
  end

  def test_base_classes_are_declared_before_subclasses
    assert_operator @models.index("  TCircleOrSquare = class(TObject)"), :<, @models.index("  TCircle = class(TCircleOrSquare)")
    assert_operator @models.index("  TPet = class(TObject)"), :<, @models.index("  TCat = class(TPet)")
  end

  def test_component_oneof_with_property_name_only_uses_schema_names
    from = method_impl(@models, "class function TPet.FromJson")
    assert_has from, "V := ANode.Find('pet_type');"
    assert_has from, "if V.AsString = 'Cat' then"
    assert_has from, "if V.AsString = 'Dog' then"
  end

  def test_discriminator_inferred_from_shared_const_property
    assert_has @models, "  TStartedOrStopped = class(TObject)"
    from = method_impl(@models, "class function TStartedOrStopped.FromJson")
    assert_has from, "V := ANode.Find('type');"
    assert_has from, "if V.AsString = 'started' then"
    assert_has from, "if V.AsString = 'stopped' then"
    assert_has @api, "function GetEvent: TStartedOrStopped;"
  end

  def test_oneof_ref_or_null_is_a_nullable_ref_not_a_union
    decl = class_decl(@models, "TDrawing")
    assert_has decl, "property Background: TCircle read"
    assert_has decl, "property BackgroundIsNull: Boolean"
    refute_has @models, "TCircleOrNull"
  end

  def test_oneof_without_discriminator_is_raw_json
    assert_has class_decl(@models, "TDrawing"), "property Extra: OpenApi.Json.TJsonNode read"
    assert_has @api, "function GetLoose: OpenApi.Json.TJsonNode;"
    assert_match(/Drawing\.extra: kept as TJsonNode/, @gen.notes.join("\n"))
  end

  def test_recursive_schemas_compile_shape
    decl = class_decl(@models, "TNode")
    assert_has decl, "property Children: TNodeList read"
    assert_has decl, "property Parent: TNode read"
    assert_has decl, "property ParentIsNull: Boolean"
    assert_has @models, "  TNode = class;\n"
  end

  def test_type_union_with_null_is_nullable_scalar
    decl = class_decl(@models, "TNode")
    assert_has decl, "property Value: Int64 read"
    assert_has decl, "property ValueIsNull: Boolean"
  end

  def test_mixed_scalar_types_fall_back_to_raw_json
    decl = class_decl(@models, "TNode")
    assert_has decl, "property Mixed: OpenApi.Json.TJsonNode read"
    assert_has decl, "property MixedIsNull: Boolean"
  end

  def test_case_insensitive_property_collisions_are_disambiguated
    decl = class_decl(@models, "TNode")
    assert_has decl, "property Id: string read FId write SetId;"
    assert_has decl, "property Id2: string read FId2 write SetId2;"
  end

  def test_has_flag_colliding_with_a_real_property_is_disambiguated
    decl = class_decl(@models, "TNode")
    assert_has decl, "property HasEta: string read FHasEta write SetHasEta;"
    # The flag of property Eta must not reuse the name of the real property HasEta.
    assert_has decl, "property HasEta2: Boolean read FHasEta2 write FHasEta2;"
    names = decl.scan(/^    property (\w+):/).flatten.map(&:downcase)
    assert_equal names.uniq.size, names.size, "duplicate property names (case-insensitive)"
  end

  def test_reserved_words_and_tobject_members_get_underscore
    decl = class_decl(@models, "TNode")
    assert_has decl, "property Type_: string read"
    assert_has decl, "property ClassName_: string read"
    assert_has decl, "property Free_: string read"
  end

  def test_digit_leading_names_are_prefixed
    assert_has class_decl(@models, "TNode"), "property N2fa: Boolean read"
    assert_has method_impl(@models, "class function TNode.FromJson"), "ANode.Find('2fa')"
  end
end
