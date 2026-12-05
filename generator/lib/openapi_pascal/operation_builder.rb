# frozen_string_literal: true

module OpenApiPascal
  # A query or header parameter held by a generated T<Operation>Params class.
  # Arrays (TStringList) are created by the constructor: they have no has_field
  # or setter, and +getter+ derives "Has" from the item count.
  ParamProp = Struct.new(:json, :loc, :type, :doc, :name, :field, :has_field, :setter, :getter, :has_name,
                         :style, :explode, keyword_init: true)

  ParamsDef = Struct.new(:name, :operation, :props)

  # A positional (required) parameter of an API method.
  Positional = Struct.new(:json, :loc, :type, :name, :doc, :style, :explode, keyword_init: true)

  Operation = Struct.new(
    :id, :http, :path, :tag, :name, :summary, :segments, :path_params, :query_params, :header_params,
    :body, :body_required, :body_name, :params_def, :params_name, :result, :accept, :skip_reason,
    keyword_init: true
  )

  ApiDef = Struct.new(:name, :tag, :operations, :scope)

  # Reads paths into Operation descriptions, grouped by first tag.
  class OperationBuilder
    HTTP_METHODS = %w[get put post delete options head patch trace].freeze
    # Names the generated method bodies use for locals.
    LOCALS = %w[Result Self LPath LQuery LExtra LBody LJson LResp FClient].freeze

    attr_reader :apis, :skipped

    def initialize(spec, schemas, unit_prefix:)
      @spec = spec
      @schemas = schemas
      @unit_prefix = unit_prefix
      @apis = []
      @skipped = []
    end

    def build
      by_tag = {}
      @spec.paths.each do |path, item|
        next unless item.is_a?(Hash)

        shared = item["parameters"] || []
        HTTP_METHODS.each do |http|
          op = item[http]
          next unless op.is_a?(Hash)

          tag = Array(op["tags"]).first.to_s
          tag = "Default" if tag.strip.empty?
          (by_tag[tag] ||= []) << [path, http, op, shared]
        end
      end
      by_tag.each do |tag, entries|
        api_name = "#{@schemas.class_prefix}#{Naming.pascal(@unit_prefix)}#{Naming.pascal(tag)}Api"
        api = ApiDef.new(@schemas.globals.claim(api_name), tag, [],
                          Naming::Scope.new(members: true, type_prefix: @schemas.class_prefix))
        api.scope.reserve("Client")
        (@schemas.classes.map(&:name) + @schemas.lists.values.map(&:name)).each { |n| api.scope.reserve(n) }
        entries.each do |path, http, op, shared|
          built = build_operation(api, path, http, op, shared)
          (built.skip_reason ? @skipped : api.operations) << built
        end
        @apis << api unless api.operations.empty?
      end
      @schemas.complete
      self
    end

    private

    def build_operation(api, path, http, op, shared)
      id = op["operationId"] || "#{http}_#{path}"
      operation = Operation.new(id: id, http: http.upcase, path: path, tag: api.tag,
                                summary: Pascal.comment_text(op["summary"] || op["description"]),
                                path_params: [], query_params: [], header_params: [])
      scope = Naming::Scope.new(taken: LOCALS)
      optional = []
      merge_params(shared, op["parameters"] || []).each do |param|
        reason = collect_param(operation, param, optional, scope)
        return skip(operation, reason) if reason
      end
      reason = build_segments(operation) || build_body(operation, op, scope)
      return skip(operation, reason) if reason

      operation.name = api.scope.claim(Naming.pascal(id))
      build_result(operation, op)
      build_params(operation, optional, scope)
      operation
    end

    def skip(operation, reason)
      operation.skip_reason = reason
      operation
    end

    def merge_params(shared, own)
      merged = {}
      (shared + own).each do |raw|
        param = @spec.resolve(raw)
        next unless param.is_a?(Hash)

        merged[[param["name"], param["in"]]] = param
      end
      merged.values
    end

    def collect_param(operation, param, optional, scope)
      loc = param["in"]
      return "#{loc} parameter #{param['name']} is not supported" unless %w[path query header].include?(loc)

      ctx = "#{Naming.pascal(operation.id)}#{Naming.pascal(param['name'])}"
      type = param_type(param["schema"] || { "type" => "string" }, ctx)
      return "parameter #{param['name']} has a non-scalar type" unless type

      doc = Pascal.comment_text(param["description"])
      if param["required"] == true || loc == "path"
        pos = Positional.new(json: param["name"], loc: loc, type: type, doc: doc,
                             name: scope.claim(Naming.pascal(param["name"])), style: param["style"],
                             explode: param["explode"])
        { "path" => operation.path_params, "query" => operation.query_params,
          "header" => operation.header_params }.fetch(loc) << pos
      else
        optional << ParamProp.new(json: param["name"], loc: loc, type: type, doc: doc,
                                  style: param["style"], explode: param["explode"])
      end
      nil
    end

    # Scalars, and arrays of scalars (held as TStringList). nil when unsupported.
    def param_type(schema, ctx)
      a = @schemas.analyze(schema)
      a = @schemas.analyze(@spec.resolve(schema)) if a.kind == :ref
      case a.kind
      when :string
        @schemas.register_enum(a.schema, ctx)
        TypeRef.of(:string)
      when :int64 then TypeRef.of(:int64)
      when :double then TypeRef.of(:double)
      when :boolean then TypeRef.of(:boolean)
      when :list
        items = a.schema["items"]
        item = items.is_a?(Hash) ? @schemas.analyze(items.key?("$ref") ? @spec.resolve(items) : items) : nil
        return nil unless item && %i[string int64 double boolean].include?(item.kind)

        @schemas.register_enum(item.schema, ctx) if item.kind == :string
        TypeRef.of(:list_string)
      end
    end

    def build_segments(operation)
      operation.segments = []
      operation.path.split(/(\{[^}]+\})/).reject(&:empty?).each do |piece|
        if piece.start_with?("{")
          param = operation.path_params.find { |p| p.json == piece[1..-2] }
          return "path parameter #{piece} is not declared" unless param

          operation.segments << [:param, param]
        else
          operation.segments << [:literal, piece]
        end
      end
      nil
    end

    def json_mime?(mime)
      mime.to_s.split(";").first.to_s.strip.match?(%r{\Aapplication/(.+\+)?json\z}i)
    end

    def build_body(operation, op, scope)
      body = @spec.resolve(op["requestBody"])
      return nil unless body.is_a?(Hash)

      content = body["content"] || {}
      return nil if content.empty?

      mime = content.keys.find { |m| json_mime?(m) }
      return "request body #{content.keys.first} is not supported (no JSON alternative)" unless mime

      schema = content[mime]["schema"] || {}
      type = @schemas.type_for(schema, "#{Naming.pascal(operation.id)}Request")
      unless %i[object list_object].include?(type.kind)
        type = TypeRef.of(:json, reason: "body is not an object")
      end
      operation.body = type.with_nullable(false)
      operation.body_required = body["required"] == true
      operation.body_name = scope.claim("Body")
      nil
    end

    def build_result(operation, op)
      responses = op["responses"] || {}
      codes = responses.keys.select { |c| c.to_s.start_with?("2") }
                       .sort_by { |c| [c == "200" ? 0 : (c == "201" ? 1 : 2), c] }
      operation.result = :none
      codes.each do |code|
        response = @spec.resolve(responses[code])
        content = response.is_a?(Hash) ? (response["content"] || {}) : {}
        next if content.empty?

        mime = content.keys.find { |m| json_mime?(m) }
        operation.result =
          if mime
            json_result(operation, content[mime]["schema"])
          elsif content.keys.first.to_s.start_with?("text/")
            TypeRef.of(:text)
          else
            TypeRef.of(:bytes)
          end
        # The runtime asks for JSON unless told otherwise: file and text results name their own types.
        operation.accept = content.keys.join(", ") unless mime
        break
      end
    end

    def json_result(operation, schema)
      return TypeRef.of(:json, reason: "no schema") unless schema

      type = @schemas.type_for(schema, "#{Naming.pascal(operation.id)}Response")
      return type.with_nullable(false) if %i[object list_object].include?(type.kind)

      @schemas.note("#{operation.id}: response kept as TJsonNode (#{type.reason || type.kind})")
      TypeRef.of(:json, reason: "response is not an object")
    end

    def build_params(operation, optional, scope)
      return if optional.empty?

      klass_name = @schemas.globals.claim("#{@schemas.class_prefix}#{operation.name}Params")
      members = Naming::Scope.new(members: true, type_prefix: @schemas.class_prefix)
      optional.each { |p| p.name = members.claim(Naming.pascal(p.json)) }
      optional.each do |p|
        p.field = members.claim("F#{p.name}")
        if p.type.kind == :list_string
          p.getter = members.claim("GetHas#{p.name}")
        else
          p.has_field = members.claim("FHas#{p.name}")
          p.setter = members.claim("Set#{p.name}")
        end
        p.has_name = members.claim("Has#{p.name}")
      end
      operation.params_def = ParamsDef.new(klass_name, operation.name, optional)
      operation.params_name = scope.claim("Params")
    end
  end
end
