# frozen_string_literal: true

module OpenApiPascal
  # How a schema maps to Pascal. +kind+ is one of
  #   :string :int64 :double :boolean            value types
  #   :enum                                       a generated enumerated type (+enum+)
  #   :datetime :date                             TDateTime / TDate (ISO 8601 text kept alongside)
  #   :object                                     a generated class (+klass+)
  #   :list_object                                TObjectList<TItem> (+list+)
  #   :list_string :list_int64 :list_double :list_boolean   TArray<string> etc.
  #   :json                                       a raw TJsonNode (+reason+ says why)
  #   :bytes                                      TBytes (file downloads)
  #   :text                                       string (non-JSON text responses)
  TypeRef = Struct.new(:kind, :klass, :list, :nullable, :reason, :enum) do
    def self.of(kind, klass: nil, list: nil, reason: nil, enum: nil)
      new(kind, klass, list, false, reason, enum)
    end

    def with_nullable(value)
      copy = dup
      copy.nullable = value ? true : false
      copy
    end

    def scalar?
      %i[string int64 double boolean enum datetime date].include?(kind)
    end

    # Properties that keep the JSON text next to the typed value (<Prop>Text).
    def textual?
      %i[enum datetime date].include?(kind)
    end

    # Dynamic arrays are value types; everything else that is not scalar is an
    # owned object that must be freed.
    def dynamic_array?
      %i[list_string list_int64 list_double list_boolean].include?(kind)
    end

    def owned_object?
      %i[object list_object json].include?(kind)
    end

    def json?
      kind == :json
    end

    def pascal
      case kind
      when :string, :text then "string"
      when :int64 then "Int64"
      when :double then "Double"
      when :boolean then "Boolean"
      when :enum then enum.name
      when :datetime then "TDateTime"
      when :date then "TDate"
      when :object then klass.name
      when :list_object then "TObjectList<#{list.item.name}>"
      when :list_string then "TArray<string>"
      when :list_int64 then "TArray<Int64>"
      when :list_double then "TArray<Double>"
      when :list_boolean then "TArray<Boolean>"
      when :bytes then "TBytes"
      else Q::NODE
      end
    end
  end

  # One property of a generated class. +raw_*+ name the text companion of enum and date
  # properties (<Prop>Text), +valid_*+ the validity flag of date properties (<Prop>IsValid).
  Prop = Struct.new(
    :json, :schema, :required, :type, :doc,
    :name, :field, :has_field, :null_field, :setter, :null_setter, :has_name, :null_name,
    :raw_name, :raw_field, :raw_setter, :valid_name, :valid_field,
    keyword_init: true
  ) do
    def nullable?
      type.nullable
    end

    def date?
      %i[datetime date].include?(type.kind)
    end
  end

  # One generated class (a schema, an inline object, or the base of a union).
  ClassDef = Struct.new(
    :name, :base, :schema, :kind, :parent, :props, :keep_additional, :union, :doc, :known_const,
    :filled, :scope,
    keyword_init: true
  ) do
    # A class made only of subclasses (oneOf/anyOf with a discriminator): no properties of its own.
    def union_base?
      kind == :union
    end

    # A class whose FromJson hands objects to subclasses by discriminator value: a union base, or
    # an allOf base (properties of its own plus a discriminator).
    def dispatching?
      !union.nil?
    end

    # Properties of every ancestor (base first), then the class's own.
    def all_props
      (parent ? parent.all_props : []) + props
    end

    def subclass?
      !parent.nil?
    end

    # The class that declares FAdditionalProperties.
    def declares_additional?
      parent.nil? && (dispatching? || keep_additional)
    end

    def keeps_additional?
      dispatching? || keep_additional || !parent.nil?
    end
  end

  # A string enumeration as a Pascal enumerated type: +name+ is the type (TShipmentStatus), +base+
  # the name without the class prefix, +prefix+ the lowercase prefix of the members, +unknown+ the
  # first member (stands for any value the generator does not know, and for "not set"), +members+
  # [[json value, member name], ...], +to_text+/+from_text+ the conversion functions and +texts+
  # the constant array behind them.
  EnumDef = Struct.new(:name, :base, :prefix, :unknown, :members, :to_text, :from_text, :texts, :doc)

  # The JSON <-> TObjectList<Item> functions of one item class.
  ListDef = Struct.new(:name, :item, :from_name, :to_name)

  # A discriminator: +pairs+ is [[value, schema name], ...] (a schema may have several values) and
  # +members+ the same with the ClassDef: [[value, ClassDef], ...].
  UnionInfo = Struct.new(:prop, :member_names, :pairs, :key, :members, keyword_init: true) do
    def values
      pairs.map(&:first)
    end
  end
end
