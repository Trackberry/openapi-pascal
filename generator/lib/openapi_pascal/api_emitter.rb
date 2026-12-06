# frozen_string_literal: true

module OpenApiPascal
  # Produces one <Prefix>.Api.<Tag>.pas: the API class of one tag with the parameter classes of its operations.
  class ApiEmitter
    attr_reader :unit_name, :models_unit, :header, :apis, :skipped

    def initialize(apis, skipped, unit_name:, models_unit:, header:, model_symbols: [])
      @apis = apis
      @skipped = skipped
      @unit_name = unit_name
      @models_unit = models_unit
      @model_symbols = model_symbols
      @header = header
    end

    def render
      body = Templates.render("api.pas", self)
      units = RUNTIME_UNITS + [[models_unit, models_pattern]]
      body.sub(UsesClause::PLACEHOLDER, UsesClause.render(body, rtl: RTL_UNITS, runtime: units))
    end

    # The unit is used when the text names one of its types or functions.
    def models_pattern
      names = @model_symbols.sort_by { |n| [-n.length, n] }.map { |n| Regexp.escape(n) }
      names.empty? ? /\A\z\A/ : /\b(?:#{names.join('|')})\b/
    end

    def params_defs
      apis.flat_map { |a| a.operations.map(&:params_def) }.compact
    end

    def operations
      apis.flat_map(&:operations)
    end

    # ---- uses ---------------------------------------------------------------

    RTL_UNITS = [["SysUtils", /\b(?:TBytes|EArgumentException)\b/], ["Generics.Collections", /\bTObjectList</]].freeze
    RUNTIME_UNITS = %w[Json Types Http Client].map { |u| ["OpenApi.#{u}", /\bOpenApi\.#{u}\./] }.freeze

    def uses_clause
      UsesClause::PLACEHOLDER
    end

    # ---- documentation ------------------------------------------------------

    def doc_block(indent, summary, remarks: nil, params: [])
      lines = Pascal.xml_doc(indent, summary: summary, remarks: remarks, params: params)
      lines.empty? ? "" : "#{lines.join("\n")}\n"
    end

    # XMLDoc of one API method: the summary, the description as remarks, the parameters.
    def method_doc(op, indent)
      summary = op.summary || Pascal.first_sentence(op.description) || Pascal.doc_text("#{op.http} #{op.path}")
      remarks = op.description if op.description && op.description != summary
      params = []
      op.segments.each { |kind, p| params << [p.name, p.doc] if kind == :param }
      (op.query_params + op.header_params).each { |p| params << [p.name, p.doc] }
      params << [op.body_name, "The request body; the caller keeps ownership."] if op.body
      params << [op.params_name, "Optional parameters; nil for none."] if op.params_def
      doc_block(indent, summary, remarks: remarks, params: params)
    end

    def params_doc(d)
      doc_block(2, "Optional parameters of #{d.operation}; leave unset to omit.")
    end

    def skipped_lines
      skipped.map { |op| Pascal.comment_line("#{op.http} #{op.path} (#{op.id}): #{op.skip_reason}") }
    end

    # ---- parameter lists --------------------------------------------------

    def positional_type(type)
      type.pascal
    end

    def positional_decl(pos)
      mod = pos.type.kind == :string ? "const " : ""
      "#{mod}#{pos.name}: #{positional_type(pos.type)}"
    end

    # Declaration texts of the method parameters, in call order.
    def method_params(op, defaults: false)
      list = []
      op.segments.each { |kind, p| list << positional_decl(p) if kind == :param }
      (op.query_params + op.header_params).each { |p| list << positional_decl(p) }
      if op.body
        list << "#{op.body_name}: #{op.body.pascal}#{defaults && !op.body_required ? ' = nil' : ''}"
      end
      list << "#{op.params_name}: #{op.params_def.name}#{defaults ? ' = nil' : ''}" if op.params_def
      list
    end

    def result_pascal(op)
      op.result == :none ? nil : op.result.pascal
    end

    # "function Name(A: X;\n      B: Y): Z;" wrapped to a sane width.
    def signature(owner, op, indent, defaults:)
      keyword = op.result == :none ? "procedure" : "function"
      name = owner ? "#{owner}.#{op.name}" : op.name
      suffix = op.result == :none ? ");" : "): #{result_pascal(op)};"
      params = method_params(op, defaults: defaults)
      head = (" " * indent) + "#{keyword} #{name}"
      if params.empty?
        return op.result == :none ? "#{head};" : "#{head}: #{result_pascal(op)};"
      end

      one_line = "#{head}(#{params.join('; ')}#{suffix}"
      return one_line if one_line.length <= 110

      lines = ["#{head}(#{params.first};"]
      rest = params[1..]
      rest.each_with_index do |param, i|
        last = i == rest.size - 1
        lines << "#{' ' * (indent + 2)}#{param}#{last ? suffix : ';'}"
      end
      lines[0] = "#{head}(#{params.first}#{suffix}" if rest.empty?
      lines.join("\n")
    end

    # ---- method bodies ----------------------------------------------------

    def to_text(type, expr)
      case type.kind
      when :int64 then "#{Q::TYPES}.Int64ToText(#{expr})"
      when :boolean then "#{Q::TYPES}.BooleanToText(#{expr})"
      when :double then "#{Q::TYPES}.DoubleToText(#{expr})"
      when :enum then "#{type.enum.to_text}(#{expr})"
      when :datetime then "#{Q::TYPES}.FormatIso8601(#{expr})"
      when :date then "#{Q::TYPES}.FormatIsoDate(#{expr})"
      when :list_string then "#{Q::TYPES}.JoinValues(#{expr}, ',')"
      else expr
      end
    end

    # An enum in the path must name a member: the unknown member has no text to put in the URL.
    def path_checks(op)
      op.segments.filter_map do |kind, value|
        next unless kind == :param && value.type.kind == :enum

        "if #{value.name} = #{value.type.enum.unknown} then\n" \
          "  raise EArgumentException.Create(#{Q::TYPES}.ErrorText(#{Pascal.string_expr("#{value.name} must not be #{value.type.enum.unknown}")}));"
      end.flat_map { |l| l.split("\n") }
    end

    def path_expr(op)
      parts = op.segments.map do |kind, value|
        if kind == :literal
          Pascal.string_expr(value)
        else
          "#{Q::ENCODE_SEGMENT}(#{to_text(value.type, value.name)})"
        end
      end
      parts.join(" + ")
    end

    # An enum parameter that is the unknown member has no text to send: it is left out.
    def unless_unknown(type, expr, statement)
      type.kind == :enum ? "if #{expr} <> #{type.enum.unknown} then #{statement}" : statement
    end

    def query_add(json, type, expr, explode_list: false)
      unless_unknown(type, expr, query_add_statement(json, type, expr, explode_list))
    end

    def query_add_statement(json, type, expr, explode_list)
      name = Pascal.string_expr(json)
      case type.kind
      when :int64 then "LQuery.AddInt64(#{name}, #{expr});"
      when :boolean then "LQuery.AddBoolean(#{name}, #{expr});"
      when :list_string
        explode_list ? "LQuery.AddArray(#{name}, #{expr});" : "LQuery.Add(#{name}, #{to_text(type, expr)});"
      else "LQuery.Add(#{name}, #{to_text(type, expr)});"
      end
    end

    def explode?(p)
      # OpenAPI: form style (the query default) explodes unless told otherwise.
      p.explode.nil? ? (p.style.nil? || p.style == "form") : p.explode == true
    end

    def has_check(op, p)
      "#{op.params_name}.#{p.has_name}"
    end

    def query_lines(op)
      required = op.query_params.map { |p| query_add(p.json, p.type, p.name, explode_list: explode?(p)) }
      optional = (op.params_def ? op.params_def.props : []).select { |p| p.loc == "query" }
      return [] if required.empty? && optional.empty?

      lines = ["LQuery := #{Q::QUERY}.Create;", "try"]
      required.each { |l| lines << "  #{l}" }
      unless optional.empty?
        lines << "  if #{op.params_name} <> nil then"
        lines << "  begin"
        optional.each do |p|
          lines << "    if #{has_check(op, p)} then"
          lines << "      #{query_add(p.json, p.type, "#{op.params_name}.#{p.name}", explode_list: explode?(p))}"
        end
        lines << "  end;"
      end
      lines.concat(["  LPath := LPath + LQuery.ToQueryString;", "finally", "  LQuery.Free;", "end;"])
      lines
    end

    def header_lines(op)
      lines = []
      lines << "LExtra.SetValue('Accept', #{Pascal.string_expr(op.accept)});" if op.accept
      op.header_params.each do |p|
        lines << unless_unknown(p.type, p.name,
                                "LExtra.SetValue(#{Pascal.string_expr(p.json)}, #{to_text(p.type, p.name)});")
      end
      optional = (op.params_def ? op.params_def.props : []).select { |p| p.loc == "header" }
      unless optional.empty?
        lines << "if #{op.params_name} <> nil then"
        lines << "begin"
        optional.each do |p|
          lines << "  if #{has_check(op, p)} then"
          lines << "    #{unless_unknown(p.type, "#{op.params_name}.#{p.name}",
                                    "LExtra.SetValue(#{Pascal.string_expr(p.json)}, " \
                                    "#{to_text(p.type, "#{op.params_name}.#{p.name}")});")}"
        end
        lines << "end;"
      end
      lines
    end

    def has_headers?(op)
      !op.accept.nil? || !op.header_params.empty? || (op.params_def && op.params_def.props.any? { |p| p.loc == "header" })
    end

    def json_body?(op)
      op.body && %i[object list_object].include?(op.body.kind)
    end

    # The JSON node of a model or list body (the argument is not nil there).
    def body_to_json(op)
      op.body.kind == :list_object ? "#{op.body.list.to_name}(#{op.body_name})" : "#{op.body_name}.ToJson"
    end

    def method_body(op)
      http = Pascal.string_expr(op.http)
      body_arg = op.body ? (json_body?(op) ? "LBody" : op.body_name) : "nil"
      extra_arg = has_headers?(op) ? "LExtra" : "nil"
      send_args = "#{http}, LPath, #{body_arg}, #{extra_arg}"
      call =
        case op.result
        when :none then ["FClient.Send(#{send_args}).Free;"]
        else
          case op.result.kind
          when :json then ["Result := FClient.SendJson(#{send_args});"]
          when :bytes, :text then ["LResp := FClient.Send(#{send_args});"]
          else ["LJson := FClient.SendJson(#{send_args});"]
          end
        end

      if json_body?(op)
        call = ["LBody := nil;", "if #{op.body_name} <> nil then", "  LBody := #{body_to_json(op)};", "try"] +
               indent(call, 2) + ["finally", "  LBody.Free;", "end;"]
      end
      if has_headers?(op)
        call = ["LExtra := #{Q::HEADERS}.Create;", "try"] + indent(header_lines(op) + call, 2) +
               ["finally", "  LExtra.Free;", "end;"]
      end

      lines = path_checks(op) + ["LPath := #{path_expr(op)};"] + query_lines(op) + call
      lines.concat(post_lines(op))
      lines
    end

    def post_lines(op)
      return [] if op.result == :none

      case op.result.kind
      when :json then []
      when :bytes
        ["try", "  Result := LResp.Body;", "finally", "  LResp.Free;", "end;"]
      when :text
        ["try", "  Result := LResp.BodyText;", "finally", "  LResp.Free;", "end;"]
      else
        ["try", "  Result := #{from_json_call(op.result)}(LJson);", "finally", "  LJson.Free;", "end;"]
      end
    end

    def from_json_call(type)
      type.kind == :list_object ? type.list.from_name : "#{type.klass.name}.FromJson"
    end

    def local_vars(op)
      vars = ["LPath: string;"]
      vars << "LQuery: #{Q::QUERY};" if query_lines(op).any?
      vars << "LExtra: #{Q::HEADERS};" if has_headers?(op)
      vars << "LBody: #{Q::NODE};" if json_body?(op)
      if op.result != :none
        case op.result.kind
        when :json then nil
        when :bytes, :text then vars << "LResp: #{Q::RESPONSE};"
        else vars << "LJson: #{Q::NODE};"
        end
      end
      vars
    end

    def indent(lines, n)
      pad = " " * n
      lines.map { |l| l.empty? ? l : pad + l }
    end

    def text(lines)
      lines.join("\n")
    end

    # ---- params classes ---------------------------------------------------

    def value_param(p)
      p.type.kind == :string ? "const AValue: string" : "AValue: #{p.type.pascal}"
    end

    def prop_doc(p)
      doc_block(4, p.doc)
    end
  end
end
