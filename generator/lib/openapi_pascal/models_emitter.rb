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
      body = Templates.render("models.pas", self)
      body.sub(UsesClause::PLACEHOLDER, UsesClause.render(body, rtl: RTL_UNITS, runtime: RUNTIME_UNITS))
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

    def all_types
      @all_types ||= classes.flat_map { |c| c.props.map(&:type) }
    end

    RTL_UNITS = [["Generics.Collections", /\bTObjectList</]].freeze
    RUNTIME_UNITS = [["OpenApi.Types", /\bOpenApi\.Types\./], ["OpenApi.Json", /\bOpenApi\.Json\./]].freeze

    # The uses clause, from what the rendered unit refers to (see UsesClause).
    def uses_clause
      UsesClause::PLACEHOLDER
    end

    # ---- documentation ------------------------------------------------------

    # XMLDoc lines for a declaration at +indent+ (a string ending in a newline, or "" when there is
    # nothing to say).
    def doc_block(indent, summary, remarks: nil, params: [])
      lines = Pascal.xml_doc(indent, summary: summary, remarks: remarks, params: params)
      lines.empty? ? "" : "#{lines.join("\n")}\n"
    end

    # ---- declarations -----------------------------------------------------

    # Documentation of the <Prop>Text property.
    def raw_doc(p)
      if p.type.kind == :enum
        "The JSON text of #{p.name}, as received. A value the enumeration does not know reads as " \
          "#{p.type.enum.unknown} in #{p.name} and stays readable (and round-trips) here."
      else
        "The ISO 8601 text of #{p.name}, as received. ToJson writes it back unchanged; assigning " \
          "#{p.name} replaces it."
      end
    end

    def value_param(p)
      p.type.kind == :string ? "const AValue: #{p.type.pascal}" : "AValue: #{p.type.pascal}"
    end

    # The enumerations' own constants and conversion functions, and the list functions, are
    # declared after the classes.
    def enum_decl(e)
      names = [e.unknown] + e.members.map(&:last)
      one_line = "  #{e.name} = (#{names.join(', ')});"
      return one_line if one_line.length <= 100

      lines = Pascal.wrap_items(names, indent: 4)
      "  #{e.name} = (\n#{lines.join("\n")});"
    end

    def enum_texts_lines(e)
      items = ["''"] + e.members.map { |value, _| Pascal.string_expr(value, indent: 6) }
      body = Pascal.wrap_items(items, indent: 4)
      ["  #{e.texts}: array[#{e.name}] of string = ("] + body[0..-2] + ["#{body.last});"]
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
        # a TDate holds whole days: the time of day is dropped
        out << "  #{p.field} := #{p.type.kind == :date ? 'Trunc(AValue)' : 'AValue'};"
        out << "  #{p.raw_field} := #{typed_to_text(p, 'AValue')};" if p.type.textual?
        out << "  #{p.valid_field} := True;" if p.date?
      end
      out << "  #{p.has_field} := True;"
      out << "  #{p.null_field} := False;" if p.nullable?
      out << "end;"
      out
    end

    # TFoo.SetStatusText / SetCreatedAtText: the text is kept as given, the typed value follows.
    def raw_setter_lines(c, p)
      out = ["procedure #{c.name}.#{p.raw_setter}(const AValue: string);", "begin",
             "  #{p.raw_field} := AValue;"]
      case p.type.kind
      when :enum then out << "  #{p.field} := #{p.type.enum.from_text}(AValue);"
      when :datetime then out << "  #{p.valid_field} := #{Q::TYPES}.TryParseIso8601(AValue, #{p.field});"
      when :date then out << "  #{p.valid_field} := #{Q::TYPES}.TryParseIsoDate(AValue, #{p.field});"
      end
      out << "  #{p.has_field} := True;"
      out << "  #{p.null_field} := False;" if p.nullable?
      out << "end;"
      out
    end

    # The text of a typed value (the argument of the Text field): enum member name -> its JSON value.
    def typed_to_text(p, expr)
      case p.type.kind
      when :enum then "#{p.type.enum.to_text}(#{expr})"
      when :datetime then "#{Q::TYPES}.FormatIso8601(#{expr})"
      else "#{Q::TYPES}.FormatIsoDate(#{expr})"
      end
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
      when :enum then ["#{f} := #{p.type.enum.unknown};", "#{p.raw_field} := '';"]
      when :datetime, :date then ["#{f} := 0;", "#{p.raw_field} := '';", "#{p.valid_field} := False;"]
      when :list_string, :list_int64, :list_double, :list_boolean then ["#{f} := nil;"]
      else ["#{f}.Free;", "#{f} := nil;"]
      end
    end

    def from_expr(type)
      case type.kind
      when :string, :enum, :datetime, :date then "V.AsString"
      when :int64 then "V.AsInt64"
      when :double then "V.AsDouble"
      when :boolean then "V.AsBoolean"
      when :object then "#{type.klass.name}.FromJson(V)"
      when :list_object then "#{type.list.from_name}(V)"
      when :list_string then "OpenApi.Json.JsonToStringArray(V)"
      when :list_int64 then "OpenApi.Json.JsonToInt64Array(V)"
      when :list_double then "OpenApi.Json.JsonToDoubleArray(V)"
      when :list_boolean then "OpenApi.Json.JsonToBooleanArray(V)"
      else "V.Clone"
      end
    end

    def to_expr(type, field)
      case type.kind
      when :string, :enum, :datetime, :date then "#{Q::NODE}.NewString(#{field})"
      when :int64 then "#{Q::NODE}.NewInt64(#{field})"
      when :double then "#{Q::NODE}.NewDouble(#{field})"
      when :boolean then "#{Q::NODE}.NewBoolean(#{field})"
      when :object then "#{field}.ToJson"
      when :list_object then "#{type.list.to_name}(#{field})"
      when :list_string then "OpenApi.Json.StringArrayToJson(#{field})"
      when :list_int64 then "OpenApi.Json.Int64ArrayToJson(#{field})"
      when :list_double then "OpenApi.Json.DoubleArrayToJson(#{field})"
      when :list_boolean then "OpenApi.Json.BooleanArrayToJson(#{field})"
      else "#{field}.Clone"
      end
    end

    def read_lines(p)
      name = Pascal.string_expr(p.json)
      lines = ["V := ANode.Find(#{name});"]
      # enum and date properties are read through their text, so the exact JSON text is kept
      target = p.type.textual? ? p.raw_name : p.name
      assign = "Result.#{target} := #{from_expr(p.type)};"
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
      value = to_expr(p.type, p.type.textual? ? p.raw_field : p.field)
      guard = p.type.owned_object? ? "(#{p.field} <> nil)" : nil
      # an enum or date without text (the unknown member, a cleared value) is left out
      unset = p.type.textual? ? "(#{p.raw_field} <> '')" : nil
      if p.nullable?
        null_test = [p.null_field, (p.type.owned_object? ? "(#{p.field} = nil)" : nil)].compact.join(" or ")
        lines = ["if #{p.has_field} then", "begin", "  if #{null_test} then",
                 "    #{put.call("#{Q::NODE}.NewNull")}"]
        lines.concat(unset ? ["  else if #{unset} then", "    #{put.call(value)};", "end;"] :
                             ["  else", "    #{put.call(value)};", "end;"])
        lines
      else
        cond = [p.has_field, guard, unset].compact.join(" and ")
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
