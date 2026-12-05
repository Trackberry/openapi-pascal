# frozen_string_literal: true

module OpenApiPascal
  # How a schema maps to Pascal. +kind+ is one of
  #   :string :int64 :double :boolean            value types
  #   :object                                     a generated class (+klass+)
  #   :list_object                                a generated T<Item>List (+list+)
  #   :list_string :list_int64 :list_double :list_boolean
  #   :json                                       a raw TJsonNode (+reason+ says why)
  #   :bytes                                      TBytes (file downloads)
  #   :text                                       string (non-JSON text responses)
  TypeRef = Struct.new(:kind, :klass, :list, :nullable, :reason) do
    def self.of(kind, klass: nil, list: nil, reason: nil)
      new(kind, klass, list, false, reason)
    end

    def with_nullable(value)
      copy = dup
      copy.nullable = value ? true : false
      copy
    end

    def scalar?
      %i[string int64 double boolean].include?(kind)
    end

    # Dynamic arrays are value types; everything else that is not scalar is an
    # owned object that must be freed.
    def dynamic_array?
      %i[list_int64 list_double list_boolean].include?(kind)
    end

    def owned_object?
      %i[object list_object list_string json].include?(kind)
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
      when :object then klass.name
      when :list_object then list.name
      when :list_string then Q::STRING_LIST
      when :list_int64 then Q::INT64_ARRAY
      when :list_double then Q::DOUBLE_ARRAY
      when :list_boolean then Q::BOOLEAN_ARRAY
      when :bytes then Q::BYTES
      else Q::NODE
      end
    end
  end

  # One property of a generated class.
  Prop = Struct.new(
    :json, :schema, :required, :type, :doc,
    :name, :field, :has_field, :null_field, :setter, :null_setter, :has_name, :null_name,
    keyword_init: true
  ) do
    def nullable?
      type.nullable
    end
  end

  # One generated class (a schema, an inline object, or the base of a union).
  ClassDef = Struct.new(
    :name, :base, :schema, :kind, :parent, :props, :keep_additional, :union, :doc, :known_const,
    keyword_init: true
  ) do
    def union_base?
      kind == :union
    end

    def subclass?
      !parent.nil?
    end

    # The class that declares FAdditionalProperties.
    def declares_additional?
      parent.nil? && (union_base? || keep_additional)
    end

    def keeps_additional?
      union_base? || keep_additional || !parent.nil?
    end
  end

  ListDef = Struct.new(:name, :item)

  # A discriminated union: +members+ is [[discriminator value, ClassDef], ...].
  UnionInfo = Struct.new(:prop, :member_names, :values, :key, :members, keyword_init: true)
end
