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
    assert_has @models, "property Shapes: TObjectList<TCircleOrSquare> read"
    assert_has @models, "function CircleOrSquareListFromJson(ANode: OpenApi.Json.TJsonNode): TObjectList<TCircleOrSquare>;"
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
    assert_has decl, "property Children: TObjectList<TNode> read"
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

class DiscriminatorsTest < Minitest::Test
  include TestHelper

  def setup
    @models, @api, @gen = generate(fixture_spec("discriminators31.json"))
  end

  def test_every_mapping_value_of_a_subclass_dispatches_to_it
    car = method_impl(@models, "class function TVehicle.FromJson")
    assert_has car, "if V.AsString = 'car' then"
    assert_has car, "if V.AsString = 'auto' then"
    assert_equal 2, car.scan("Result := TCar.FromJson(ANode);").size
    animal = method_impl(@models, "class function TAnimal.FromJson")
    assert_equal 2, animal.scan("Result := TDog.FromJson(ANode);").size
    assert_has animal, "if V.AsString = 'Bird' then"
  end

  def test_allof_base_is_a_dispatching_class_with_its_own_properties
    decl = class_decl(@models, "TAnimal")
    assert_has decl, "function ToJson: OpenApi.Json.TJsonNode; virtual;"
    assert_has decl, "property Name: string read"
    assert_has decl, "FAdditionalProperties"
    from = method_impl(@models, "class function TAnimal.FromJson")
    assert_has from, "Result := TAnimal.Create;"
    assert_has from, "Result.Name := V.AsString;"
  end

  def test_allof_subclasses_inherit_and_declare_only_their_own_properties
    assert_has @models, "  TDog = class(TAnimal)"
    dog = class_decl(@models, "TDog")
    assert_has dog, "property Bark: Boolean"
    refute_has dog, "property Name"
    refute_has dog, "property Kind"
    refute_has dog, "FAdditionalProperties"
    cat = class_decl(@models, "TCat")
    refute_has cat, "property Name", "a property the base declares is not redeclared"
    from = method_impl(@models, "class function TDog.FromJson")
    assert_has from, "Result.Kind := V.AsString;"
    assert_has from, "Result.Bark := V.AsBoolean;"
    to = method_impl(@models, "function TDog.ToJson")
    assert_operator to.index("'kind'"), :<, to.index("'bark'")
  end

  def test_subclass_treats_base_properties_as_known_members
    members = @models[/AnimalMembers: array.*?\);/m]
    assert_has members, "'kind'"
    dog_members = @models[/DogMembers: array.*?\);/m]
    assert_has dog_members, "'kind'"
    assert_has dog_members, "'bark'"
  end

  def test_base_is_declared_before_subclasses
    assert_operator @models.index("  TAnimal = class(TObject)"), :<, @models.index("  TDog = class(TAnimal)")
  end

  def test_allof_base_with_closed_additional_properties_still_compiles_the_subclass
    spec = doc_with(
      "Base" => { "type" => "object", "additionalProperties" => false, "properties" => { "k" => { "type" => "string" } },
                  "discriminator" => { "propertyName" => "k" } },
      "Kid" => { "allOf" => [{ "$ref" => "#/components/schemas/Base" },
                             { "type" => "object", "properties" => { "x" => { "type" => "integer" } } }] }
    )
    models, = generate(spec)
    assert_has models, "  TKid = class(TBase)"
    assert_has class_decl(models, "TBase"), "property AdditionalProperties"
    assert_has method_impl(models, "class function TBase.FromJson"), "if V.AsString = 'Kid' then"
  end

  def test_schema_that_only_wraps_the_base_is_not_a_subclass
    spec = doc_with(
      "Base" => { "type" => "object", "properties" => { "k" => { "type" => "string" } },
                  "discriminator" => { "propertyName" => "k" } },
      "Alias" => { "allOf" => [{ "$ref" => "#/components/schemas/Base" }] }
    )
    models, = generate(spec)
    refute_has models, "TAlias"
    refute_has method_impl(models, "class function TBase.FromJson"), "Alias"
  end
end

class AllOfChainTest < Minitest::Test
  include TestHelper

  def test_chain_derives_level_by_level_and_base_dispatches_to_every_level
    models, _api, gen = generate(fixture_spec("chain31.json"), unit_prefix: "Ch")
    assert_has models, "  TMid = class(TBase)"
    assert_has models, "  TLeaf = class(TMid)"
    base = method_impl(models, "class function TBase.FromJson")
    assert_has base, "Result := TLeaf.FromJson(ANode);"
    assert_has base, "Result := TMid.FromJson(ANode);"
    refute_has models, "  TLeaf = class(TObject)"
    assert_equal 1, gen.notes.count { |n| n.include?("Stray") }
    assert_has gen.notes.join, "not wired as a subclass"
  end

  def test_intermediate_class_dispatches_over_its_own_subtree
    models, = generate(fixture_spec("chain31.json"), unit_prefix: "Ch")
    mid = method_impl(models, "class function TMid.FromJson")
    assert_has mid, "Result := TLeaf.FromJson(ANode);"
    refute_has mid, "TStray"
  end

  def test_nested_discriminators_wire_the_same_in_either_schema_order
    [false, true].each do |reversed|
      src = JSON.parse(File.read(File.join(TestHelper::FIXTURES, "chain31.json")))
      schemas = src["components"]["schemas"]
      schemas.delete("Stray")
      schemas["Base"]["discriminator"]["mapping"].delete("x")
      schemas["Mid"]["discriminator"] = { "propertyName" => "t", "mapping" => { "c" => "#/components/schemas/Leaf" } }
      src["components"]["schemas"] = schemas.to_a.reverse.to_h if reversed
      models, _api, gen = generate(src, unit_prefix: "Ch")
      assert_has models, "  TLeaf = class(TMid)"
      assert_has method_impl(models, "class function TMid.FromJson"), "Result := TLeaf.FromJson(ANode);"
      assert_has method_impl(models, "class function TBase.FromJson"), "Result := TLeaf.FromJson(ANode);"
      assert_empty gen.notes, "reversed=#{reversed}"
    end
  end
end
