# frozen_string_literal: true

module OpenApiPascal
  # Produces <Prefix>.Models.pas.
  class ModelsEmitter
    attr_reader :unit_name, :version_const, :api_version, :header

    def initialize(schemas, unit_name:, version_const:, api_version:, header:)
      @schemas = schemas
      @unit_name = unit_name
      @version_const = version_const
      @api_version = api_version
      @header = header
    end

    def render
      Templates.render("models.pas", self)
    end

    # ---- structure --------------------------------------------------------

    def classes
      @classes ||= begin
        done = {}
        out = []
        visit = lambda do |c|
          next if done[c.name]

          visit.call(c.parent) if c.parent
          done[c.name] = true
          out << c
        end
        @schemas.classes.each { |c| visit.call(c) }
        out
      end
    end

    def lists
      @schemas.lists.values
    end

    def enums
      @schemas.enums
    end

    def uses_types_unit?
      all_types.any?(&:dynamic_array?)
    end

    def helper_kinds
      all_types.map(&:kind).select { |k| k.to_s.start_with?("list_") && k != :list_object }.uniq
    end

    def all_types
      @all_types ||= classes.flat_map { |c| c.props.map(&:type) }
    end

    # ---- declarations -----------------------------------------------------

    def value_param(p)
      p.type.kind == :string ? "const AValue: #{p.type.pascal}" : "AValue: #{p.type.pascal}"
    end

    def needs_destructor?(c)
      c.declares_additional? || c.props.any? { |p| p.type.owned_object? }
    end

    def known_array_lines(c)
      names = c.all_props.map { |p| Pascal.string_expr(p.json) }
      body = Pascal.wrap_items(names, indent: 4)
      ["  #{c.known_const}: array[0..#{names.size - 1}] of string = ("] + body[0..-2] + ["#{body.last});"]
    end

    # ---- implementation ---------------------------------------------------

    def setter_lines(c, p)
      cls = c.name
      out = ["procedure #{cls}.#{p.setter}(#{value_param(p)});", "begin"]
      if p.type.owned_object?
        out << "  if #{p.field} <> AValue then"
        out << "  begin"
        out << "    #{p.field}.Free;"
        out << "    #{p.field} := AValue;"
        out << "  end;"
      else
        out << "  #{p.field} := AValue;"
      end
      out << "  #{p.has_field} := True;"
      out << "  #{p.null_field} := False;" if p.nullable?
      out << "end;"
      out
    end

    def null_setter_lines(c, p)
      out = ["procedure #{c.name}.#{p.null_setter}(AValue: Boolean);", "begin",
             "  #{p.null_field} := AValue;", "  if AValue then", "  begin"]
      out.concat(clear_lines(p).map { |l| "    #{l}" })
      out << "    #{p.has_field} := True;"
      out << "  end;"
      out << "end;"
      out
    end

    def clear_lines(p)
      f = p.field
      case p.type.kind
      when :string then ["#{f} := '';"]
      when :int64, :double then ["#{f} := 0;"]
      when :boolean then ["#{f} := False;"]
      when :list_string, :list_int64, :list_double, :list_boolean then ["#{f} := nil;"]
      else ["#{f}.Free;", "#{f} := nil;"]
      end
    end

    def from_expr(type)
      case type.kind
      when :string then "V.AsString"
      when :int64 then "V.AsInt64"
      when :double then "V.AsDouble"
      when :boolean then "V.AsBoolean"
      when :object then "#{type.klass.name}.FromJson(V)"
      when :list_object then "#{type.list.name}.FromJson(V)"
      when :list_string then "OpenApi.Json.JsonToStringArray(V)"
      when :list_int64 then "JsonToInt64Array(V)"
      when :list_double then "JsonToDoubleArray(V)"
      when :list_boolean then "JsonToBooleanArray(V)"
      else "V.Clone"
      end
    end

    def to_expr(type, field)
      case type.kind
      when :string then "#{Q::NODE}.NewString(#{field})"
      when :int64 then "#{Q::NODE}.NewInt64(#{field})"
      when :double then "#{Q::NODE}.NewDouble(#{field})"
      when :boolean then "#{Q::NODE}.NewBoolean(#{field})"
      when :object, :list_object then "#{field}.ToJson"
      when :list_string then "OpenApi.Json.StringArrayToJson(#{field})"
      when :list_int64 then "Int64ArrayToJson(#{field})"
      when :list_double then "DoubleArrayToJson(#{field})"
      when :list_boolean then "BooleanArrayToJson(#{field})"
      else "#{field}.Clone"
      end
    end

    def read_lines(p)
      name = Pascal.string_expr(p.json)
      lines = ["V := ANode.Find(#{name});"]
      assign = "Result.#{p.name} := #{from_expr(p.type)};"
      if p.nullable?
        lines.concat(["if V <> nil then", "begin", "  if V.Kind = #{Q.kind(:null)} then",
                      "    Result.#{p.null_name} := True", "  else", "    #{assign}", "end;"])
      else
        lines.concat(["if (V <> nil) and (V.Kind <> #{Q.kind(:null)}) then", "  #{assign}"])
      end
      lines
    end

    def write_lines(p)
      name = Pascal.string_expr(p.json)
      put = ->(expr) { "Result.Put(#{name}, #{expr})" }
      value = to_expr(p.type, p.field)
      guard = p.type.owned_object? ? "(#{p.field} <> nil)" : nil
      if p.nullable?
        null_test = [p.null_field, (p.type.owned_object? ? "(#{p.field} = nil)" : nil)].compact.join(" or ")
        ["if #{p.has_field} then", "begin", "  if #{null_test} then",
         "    #{put.call("#{Q::NODE}.NewNull")}", "  else", "    #{put.call(value)};", "end;"]
      else
        cond = [p.has_field, guard].compact.join(" and ")
        ["if #{cond} then", "  #{put.call(value)};"]
      end
    end

    def indent(lines, n)
      pad = " " * n
      lines.map { |l| l.empty? ? l : pad + l }
    end

    def text(lines)
      lines.join("\n")
    end
  end
end
