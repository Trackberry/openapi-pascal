# frozen_string_literal: true

require "set"

module OpenApiPascal
  # Turns JSON schemas into ClassDef / ListDef / TypeRef descriptions.
  class SchemaBuilder
    Analysis = Struct.new(:ref, :schema, :nullable, :kind)

    TRIVIAL_KEYS = %w[description title example examples nullable discriminator default deprecated
                      readOnly writeOnly externalDocs x-enumDescriptions].freeze

    # Names the generated units already use: the RTL identifiers the generated code refers to
    # unqualified (see Q) and the unit qualifier of the runtime.
    RESERVED_GLOBALS = (Q::RTL_NAMES + Q::UNITS).freeze

    attr_reader :classes, :lists, :enums, :notes, :globals, :class_prefix

    # +enum_plan+ (see #enum_plan) names the string enumerations before anything else is named, in
    # an order that depends on the enumerations only, never on the order the schemas are visited.
    def initialize(spec, class_prefix: "T", taken: [], enum_plan: nil)
      @spec = spec
      @class_prefix = class_prefix
      @globals = Naming::Scope.new(taken: RESERVED_GLOBALS + taken)
      @classes = []
      @lists = {}
      @enums = []
      @enum_defs = {}
      @enum_seen = {}
      @component_classes = {}
      @component_types = {}
      @unions = {}
      @notes = []
      @filled = 0
      @finalized = 0
      (enum_plan || []).each { |values, ctx, doc| @enum_defs[values] = build_enum(ctx, values, doc) }
    end

    # [[values, type name stem, description], ...] of every string enumeration met so far, in the
    # order the types are named. Enumerations are equal when their value lists are (descriptions
    # and examples do not count). The stem is the shortest (then alphabetically first) of the names
    # the enumeration was met under, the description the one found under that name, and the list
    # is sorted by stem, so the names do not depend on which schema the traversal reached first.
    def enum_plan
      @enum_seen.map do |values, seen|
        ctx, doc = seen.min_by { |c, _| [c.length, c] }
        doc ||= seen.map(&:last).compact.min
        [values, ctx, doc]
      end.sort_by { |values, ctx, _| [ctx, values.join("\0")] }
    end

    def schemas
      @spec.components("schemas")
    end

    # Registers every component schema. Call once, then use type_for for
    # operation bodies, then complete.
    def build
      schemas.each do |name, raw|
        a = analyze(raw)
        next if a.kind == :ref

        create_component_class(name, raw) if a.kind == :object
      end
      schemas.each do |name, raw|
        a = analyze(raw)
        next unless a.kind == :union

        base = make_union(a.schema, name)
        @component_classes[name] = base if base
        note("#{name}: oneOf/anyOf without a usable discriminator, kept as TJsonNode") unless base
      end
      wire_inheritance
      schemas.each_key { |name| component_type(name) }
      complete
    end

    # Fills properties of classes found since the last call and assigns the
    # Pascal member names.
    def complete
      while @filled < @classes.size
        fill(@classes[@filled])
        @filled += 1
      end
      while @finalized < @classes.size
        finalize_names(@classes[@finalized])
        @finalized += 1
      end
    end

    # ---- analysis ---------------------------------------------------------

    def null_schema?(schema)
      schema.is_a?(Hash) && (schema["type"] == "null" || schema["enum"] == [nil] ||
                             (schema.key?("const") && schema["const"].nil?))
    end

    def analyze(schema)
      schema = {} unless schema.is_a?(Hash)
      nullable = false
      s = schema
      guard = 0
      loop do
        guard += 1
        raise Error, "schema nested too deeply" if guard > 60
        return Analysis.new(s["$ref"], s, nullable || s["nullable"] == true, :ref) if s["$ref"]

        nullable ||= s["nullable"] == true
        if s["type"].is_a?(Array)
          nullable ||= s["type"].include?("null")
          rest = s["type"] - ["null"]
          s = s.merge("type" => rest.empty? ? "null" : (rest.size == 1 ? rest.first : rest))
        end
        peeled = peel_union(s)
        if peeled
          nullable ||= peeled[:nullable]
          s = peeled[:schema]
          next if peeled[:again]
        end
        break
      end
      Analysis.new(nil, s, nullable, classify(s))
    end

    def classify(s)
      return :object if s["allOf"].is_a?(Array)

      members = s["oneOf"] || s["anyOf"]
      return(union_info(s) ? :union : :json) if members.is_a?(Array)

      props = s["properties"]
      has_props = props.is_a?(Hash) && !props.empty?
      case s["type"]
      when "object" then has_props ? :object : :json
      when "array" then :list
      when "string" then :string
      when "integer" then :int64
      when "number" then :double
      when "boolean" then :boolean
      when nil
        if has_props then :object
        elsif string_enum(s) || s["const"].is_a?(String) then :string
        else :json
        end
      else :json
      end
    end

    # ---- types ------------------------------------------------------------

    # +ctx+ is the Pascal name (without class prefix) used for inline classes
    # and enum constants found while resolving this schema.
    def type_for(schema, ctx)
      a = analyze(schema)
      if a.kind == :ref
        return resolve_ref_type(a.ref, ctx).then { |t| t.with_nullable(a.nullable || t.nullable) }
      end

      s = a.schema
      type =
        case a.kind
        when :object then TypeRef.of(:object, klass: inline_class(s, ctx))
        when :union
          base = make_union(s, nil)
          if base
            TypeRef.of(:object, klass: base)
          else
            note("#{ctx}: oneOf/anyOf union not mappable to classes, kept as TJsonNode")
            TypeRef.of(:json, reason: "union without usable discriminator")
          end
        when :string then string_type(s, ctx)
        when :int64 then TypeRef.of(:int64)
        when :double then TypeRef.of(:double)
        when :boolean then TypeRef.of(:boolean)
        when :list then list_type(s, ctx)
        else TypeRef.of(:json, reason: json_reason(s))
        end
      type.with_nullable(a.nullable)
    end

    def resolve_ref_type(ref, ctx)
      if ref.start_with?("#/components/schemas/")
        name = @spec.ref_name(ref)
        raise Error, "unresolved $ref #{ref}" unless schemas.key?(name)

        component_type(name)
      else
        type_for(@spec.lookup(ref), ctx)
      end
    end

    def component_type(name)
      return @component_types[name] if @component_types.key?(name)

      if (klass = @component_classes[name])
        return @component_types[name] = TypeRef.of(:object, klass: klass)
      end

      @component_types[name] = TypeRef.of(:json, reason: "recursive alias")
      @component_types[name] = type_for(schemas.fetch(name), Naming.pascal(name))
    end

    def list_type(schema, ctx)
      items = schema["items"]
      return TypeRef.of(:json, reason: "array without items") unless items.is_a?(Hash)

      # Arrays of strings stay arrays of strings whatever the format: an inline enum or date-time
      # item does not become a type of its own, so unknown values and exact text survive.
      inline = analyze(items)
      if inline.kind == :string
        return TypeRef.of(:json, reason: "array with nullable scalar items") if inline.nullable

        return TypeRef.of(:list_string)
      end

      it = type_for(items, ctx)
      if it.nullable && it.scalar?
        return TypeRef.of(:json, reason: "array with nullable scalar items")
      end

      case it.kind
      when :string, :enum, :datetime, :date then TypeRef.of(:list_string)
      when :int64 then TypeRef.of(:list_int64)
      when :double then TypeRef.of(:list_double)
      when :boolean then TypeRef.of(:list_boolean)
      when :object then TypeRef.of(:list_object, list: list_for(it.klass))
      else TypeRef.of(:json, reason: "array of #{it.kind == :json ? 'free-form values' : it.kind}")
      end
    end

    def list_for(klass)
      @lists[klass.name] ||= begin
        base = "#{klass.base}List"
        ListDef.new(base, klass, @globals.claim("#{base}FromJson"), @globals.claim("#{base}ToJson"))
      end
    end

    def json_reason(s)
      if s["type"].is_a?(Array) then "mixed types #{s['type'].join('/')}"
      elsif s["type"] == "object" || s["additionalProperties"] then "free-form object or map"
      elsif s["oneOf"] || s["anyOf"] then "union"
      elsif s["type"].nil? then "no type"
      else "type #{s['type']}"
      end
    end

    # ---- enums ------------------------------------------------------------

    def string_enum(s)
      values = s["enum"]
      return nil unless values.is_a?(Array)

      strings = values.compact
      strings.all? { |v| v.is_a?(String) } && !strings.empty? ? strings : nil
    end

    # string: an enumerated type, a date or date-time, or plain text.
    def string_type(s, ctx)
      enum = register_enum(s, ctx)
      return TypeRef.of(:enum, enum: enum) if enum

      case s["format"]
      when "date-time" then TypeRef.of(:datetime)
      when "date" then TypeRef.of(:date)
      else TypeRef.of(:string)
      end
    end

    # The EnumDef of a string enum schema (one per distinct schema), or nil when +s+ is no string enum.
    def register_enum(s, ctx)
      values = string_enum(s)
      return nil unless values

      # The same list of values (an allOf copies the properties of its members into every class that
      # lists them) gives the same type, wherever it is found.
      key = values.uniq
      (@enum_seen[key] ||= []) << [ctx, Pascal.doc_text(s["description"])]
      @enum_defs[key] ||= build_enum(ctx, key, Pascal.doc_text(s["description"]))
    end

    # TShipmentStatus = (ssUnknown, ssInTransit, ...): members are prefix + PascalCased value, the
    # prefix is the initials of the type name (extended until every member name is free), and
    # <prefix>Unknown comes first. The members are global identifiers (unscoped enumeration, the
    # only form both Delphi 10 and FPC 3.2.2 compile alike), so each one is claimed in +globals+.
    def build_enum(ctx, values, doc)
      type_name = @globals.claim("#{@class_prefix}#{ctx}")
      base = type_name.delete_prefix(@class_prefix)
      names = enum_member_names(values)
      prefix = enum_prefix(base, names)
      members = values.zip(names).map { |value, name| [value, @globals.claim("#{prefix}#{name}")] }
      unknown = @globals.claim("#{prefix}Unknown")
      def_ = EnumDef.new(type_name, base, prefix, unknown, members,
                         @globals.claim("#{base}ToText"), @globals.claim("#{base}FromText"),
                         @globals.claim("#{base}Texts"), doc)
      @enums << def_
      def_
    end

    # PascalCased values, unique within the enumeration and distinct from "Unknown".
    def enum_member_names(values)
      used = Set.new(["unknown"])
      values.map do |value|
        base = Naming.pascal(value.empty? ? "Empty" : value)
        name = base
        n = 2
        while used.include?(name.downcase)
          name = "#{base}#{n}"
          n += 1
        end
        used << name.downcase
        name
      end
    end

    # Lowercase prefix of the member names: the first letters of each word of the type name
    # (ShipmentStatus: ss), taking more letters per word until no member name is taken yet, so two
    # enumerations whose names share initials still get names of their own.
    def enum_prefix(base, names)
      words = base.scan(/[A-Z][a-z0-9]*|[a-z0-9]+/)
      words = [base] if words.empty?
      longest = words.map(&:length).max
      candidates = (1..longest).map { |k| words.map { |w| w[0, k] }.join.downcase }.uniq
      candidates.reject! { |c| c.length < 2 }
      candidates << base.downcase[0, 2] if candidates.empty?
      all = names + ["Unknown"]
      candidates.find { |c| all.none? { |m| @globals.taken?("#{c}#{m}") } } || candidates.last
    end

    # ---- classes ----------------------------------------------------------

    def create_component_class(name, raw)
      base = Naming.pascal(name)
      klass = ClassDef.new(name: @globals.claim("#{@class_prefix}#{base}"), base: base, schema: raw,
                           kind: :object, props: [], doc: Pascal.doc_text(raw["description"]))
      @classes << klass
      @component_classes[name] = klass
    end

    def inline_class(schema, ctx)
      klass = ClassDef.new(name: @globals.claim("#{@class_prefix}#{ctx}"), base: ctx, schema: schema,
                           kind: :object, props: [], doc: Pascal.doc_text(schema["description"]))
      @classes << klass
      klass
    end

    # The class used for an inline object that is the body or result of an operation.
    def class_for_inline(schema, ctx)
      type_for(schema, ctx)
    end

    def collect_props(schema, acc = {}, req = Set.new, seen = [])
      s = schema
      if s.is_a?(Hash) && s["$ref"]
        return [acc, req] if seen.include?(s["$ref"])

        seen += [s["$ref"]]
        s = @spec.resolve(s)
      end
      return [acc, req] unless s.is_a?(Hash)

      Array(s["allOf"]).each { |member| collect_props(member, acc, req, seen) }
      (s["properties"] || {}).each { |k, v| acc[k] = v }
      req.merge(Array(s["required"]))
      [acc, req]
    end

    def additional_false?(schema)
      s = @spec.resolve(schema)
      return false unless s.is_a?(Hash)

      s["additionalProperties"] == false ||
        (s["allOf"].is_a?(Array) && s["allOf"].all? { |m| additional_false?(m) })
    end

    def fill(klass)
      return if klass.filled

      klass.filled = true
      fill(klass.parent) if klass.parent
      return if klass.union_base?

      props, req = collect_props(klass.schema)
      inherited = klass.parent ? klass.parent.all_props.map(&:json) : []
      props = props.reject { |json, _| inherited.include?(json) }
      klass.keep_additional = !additional_false?(klass.schema)
      klass.props = props.map do |json, schema|
        type = type_for(schema, "#{klass.base}#{Naming.pascal(json)}")
        note("#{klass.base}.#{json}: kept as TJsonNode (#{type.reason})") if type.json?
        Prop.new(json: json, schema: schema, required: req.include?(json), type: type,
                 doc: description_of(schema))
      end
    end

    def description_of(schema)
      s = @spec.resolve(schema)
      d = schema.is_a?(Hash) && schema["description"] ? schema["description"] : (s.is_a?(Hash) ? s["description"] : nil)
      Pascal.doc_text(d)
    end

    # Pascal member names, assigned once parents are known.
    def finalize_names(klass)
      return if klass.scope

      finalize_names(klass.parent) if klass.parent
      scope = klass.parent&.scope&.fork
      unless scope
        scope = Naming::Scope.new(members: true, type_prefix: @class_prefix, shadow: @globals)
        @classes.each { |c| scope.reserve(c.name) }
      end
      klass.scope = scope
      scope.reserve("#{klass.base}Members")
      klass.props.each { |p| p.name = scope.claim(Naming.pascal(p.json)) }
      %w[FAdditionalProperties GetAdditionalProperties].each { |n| scope.reserve(n) }
      klass.props.each do |p|
        p.field = scope.claim("F#{p.name}")
        p.has_field = scope.claim("FHas#{p.name}")
        p.setter = scope.claim("Set#{p.name}")
        p.has_name = scope.claim("Has#{p.name}")
        if p.type.textual?
          p.raw_name = scope.claim("#{p.name}Text")
          p.raw_field = scope.claim("F#{p.name}Text")
          p.raw_setter = scope.claim("Set#{p.name}Text")
        end
        if p.date?
          p.valid_name = scope.claim("#{p.name}IsValid")
          p.valid_field = scope.claim("F#{p.name}IsValid")
        end
        next unless p.nullable?

        p.null_field = scope.claim("F#{p.name}IsNull")
        p.null_setter = scope.claim("Set#{p.name}IsNull")
        p.null_name = scope.claim("#{p.name}IsNull")
      end
      known = klass.all_props.map(&:json)
      klass.known_const = known.empty? || !klass.keeps_additional? ? nil : @globals.claim("#{klass.base}Members")
    end

    # ---- unions -----------------------------------------------------------

    # A discriminator description for a oneOf/anyOf of $refs, or nil.
    def union_info(s)
      members = s["oneOf"] || s["anyOf"]
      return nil unless members.is_a?(Array)

      members = members.reject { |m| null_schema?(m) }
      return nil if members.size < 2 || !members.all? { |m| m.is_a?(Hash) && m["$ref"] }

      names = members.map { |m| @spec.ref_name(m["$ref"]) }
      return nil unless names.uniq.size == names.size && names.all? { |n| schemas.key?(n) }

      disc = s["discriminator"]
      prop = disc.is_a?(Hash) ? disc["propertyName"] : nil
      pairs = []
      if prop
        (disc["mapping"] || {}).each do |value, ref|
          name = @spec.ref_name(ref)
          pairs << [value, name] if names.include?(name)
        end
        names.each do |n|
          pairs << [const_value(n, prop) || n, n] unless pairs.any? { |_, name| name == n }
        end
      else
        prop = infer_discriminator(names)
        return nil unless prop

        names.each { |n| pairs << [const_value(n, prop), n] }
      end
      values = pairs.map(&:first)
      return nil unless values.uniq.size == values.size

      key = [prop, pairs.sort_by(&:last).map(&:reverse)].inspect
      UnionInfo.new(prop: prop, member_names: names, pairs: pairs, key: key)
    end

    # allOf inheritance: a schema with properties and a discriminator, and schemas that list it in
    # their allOf, directly or through other such schemas (A <- B <- C). The base class dispatches
    # on the discriminator, straight to the most derived class a value names; subclasses derive from
    # their allOf parent and declare only what it does not. A mapped schema that cannot be wired
    # becomes a generator note instead of silently reading as the base.
    def wire_inheritance
      children = Hash.new { |h, k| h[k] = [] }
      schemas.each do |name, raw|
        next unless raw.is_a?(Hash) && raw["allOf"].is_a?(Array) && @component_classes[name]

        raw["allOf"].each do |m|
          next unless m.is_a?(Hash) && m["$ref"].to_s.start_with?("#/components/schemas/")

          base = @spec.ref_name(m["$ref"])
          children[base] << name unless base == name
        end
      end
      roots = schemas.keys.select { |name| discriminated_base?(name) }
      # A discriminated schema below another one belongs to that one's tree and dispatches its
      # own subtree there, whatever order the schemas are in.
      below = roots.select { |r| roots.any? { |o| o != r && tree_names(o, children).include?(r) && !tree_names(r, children).include?(o) } }
      (roots - below).each { |name| wire_tree(name, children) }
      below.each { |name| wire_tree(name, children) unless @component_classes[name].dispatching? }
    end

    def discriminator_of(name)
      raw = schemas[name]
      disc = raw.is_a?(Hash) ? raw["discriminator"] : nil
      disc.is_a?(Hash) && disc["propertyName"].is_a?(String) ? disc : nil
    end

    def discriminated_base?(name)
      base = @component_classes[name]
      !discriminator_of(name).nil? && !base.nil? && !base.union_base? && !base.dispatching?
    end

    # Names reachable from +root_name+ through allOf, ignoring everything but the graph.
    def tree_names(root_name, children)
      seen = { root_name => true }
      queue = [root_name]
      until queue.empty?
        children[queue.shift].each do |n|
          next if seen[n] || @component_classes[n].nil? || @component_classes[n].union_base?

          seen[n] = true
          queue << n
        end
      end
      seen.keys - [root_name]
    end

    # Wires the allOf tree under one discriminated schema: parents first, then the dispatch of
    # the root and of every intermediate class over its own subtree.
    def wire_tree(root_name, children)
      base = @component_classes[root_name]
      tree = descendants(root_name, base, children)
      return if tree.empty?

      root_disc = discriminator_of(root_name)
      plans = ([[root_name, root_disc]] + tree.map { |n, _| [n, nil] }).filter_map do |name, disc|
        sub = subtree(name, tree)
        next if sub.empty?

        own = discriminator_of(name) || disc || root_disc
        pairs = dispatch_pairs(@component_classes[name], own, sub)
        next [name, own, sub, pairs] if pairs
        next unless name == root_name

        :abort
      end
      return if plans.include?(:abort)

      tree.each { |n, parent_name| @component_classes[n].parent = @component_classes[parent_name] }
      plans.each do |name, disc, sub, pairs|
        klass = @component_classes[name]
        info = UnionInfo.new(prop: disc["propertyName"], member_names: sub, pairs: pairs, key: "allof:#{klass.base}")
        info.members = pairs.map { |value, n| [value, @component_classes[n]] }
        klass.union = info
        note_unwired_mapping(name, klass, disc, sub) if name == root_name || discriminator_of(name)
      end
      note_unwired_mapping(root_name, base, root_disc, tree.map(&:first)) if plans.none? { |n, *| n == root_name }
    end

    # Names below +name+ in +tree+ ([[name, parent name], ...]).
    def subtree(name, tree)
      out = []
      queue = [name]
      until queue.empty?
        parent = queue.shift
        tree.each do |n, p|
          next unless p == parent

          out << n
          queue << n
        end
      end
      out
    end

    # Schemas that derive from +root_name+ through allOf, however many levels deep, as
    # [[name, parent name], ...] with every parent listed before its children. Only schemas
    # that can really derive from their parent are kept (and, through them, their own
    # descendants): a subtree hanging off a schema that cannot be wired is dropped, because
    # its classes would not descend from the base.
    def descendants(root_name, base, children)
      out = []
      seen = { root_name => true }
      queue = [root_name]
      until queue.empty?
        parent_name = queue.shift
        children[parent_name].uniq.each do |n|
          next if seen[n]
          next unless inheritable?(base, @component_classes[n])

          seen[n] = true
          out << [n, parent_name]
          queue << n
        end
      end
      out
    end

    def note_unwired_mapping(name, base, disc, wired)
      (disc["mapping"] || {}).each_value do |ref|
        target = @spec.ref_name(ref)
        next if target == name || wired.include?(target) || !@component_classes[target]

        note("#{base.base}: discriminator mapping #{target} is not wired as a subclass " \
             "(it must derive from #{name} through allOf and not have another base), so it is read as #{base.base}")
      end
    end

    def inheritable?(base, kid)
      return false if kid.nil? || kid.parent || kid.union_base? || kid.equal?(base)

      ancestor = base
      while ancestor
        return false if ancestor.equal?(kid)

        ancestor = ancestor.parent
      end
      true
    end

    # [[value, schema name], ...] for the classes below +klass+, or nil when two values collide.
    def dispatch_pairs(klass, disc, sub)
      prop = disc["propertyName"]
      pairs = []
      (disc["mapping"] || {}).each do |value, ref|
        name = @spec.ref_name(ref)
        pairs << [value, name] if sub.include?(name)
      end
      sub.each { |n| pairs << [const_value(n, prop) || n, n] unless pairs.any? { |_, name| name == n } }
      return pairs if pairs.map(&:first).uniq.size == pairs.size

      note("#{klass.base}: discriminator values are not unique, subclasses not generated")
      nil
    end

    def const_value(schema_name, prop)
      props, = collect_props({ "$ref" => "#/components/schemas/#{schema_name}" })
      p = props[prop]
      return nil unless p

      p = @spec.resolve(p)
      return p["const"] if p["const"].is_a?(String)

      p["enum"].is_a?(Array) && p["enum"].size == 1 && p["enum"].first.is_a?(String) ? p["enum"].first : nil
    end

    def infer_discriminator(names)
      first, = collect_props({ "$ref" => "#/components/schemas/#{names.first}" })
      first.each_key do |prop|
        values = names.map { |n| const_value(n, prop) }
        return prop if values.none?(&:nil?) && values.uniq.size == values.size
      end
      nil
    end

    def make_union(s, base_name)
      info = union_info(s)
      return nil unless info
      return @unions[info.key] if @unions.key?(info.key)

      members = info.member_names.map { |n| @component_classes[n] }
      return nil if members.any? { |c| c.nil? || c.parent || c.union_base? }

      base = base_name ? Naming.pascal(base_name) : info.member_names.map { |n| Naming.pascal(n) }.join("Or")
      klass = ClassDef.new(name: @globals.claim("#{@class_prefix}#{base}"), base: base, schema: s, kind: :union,
                           props: [], union: info, doc: Pascal.doc_text(s["description"]))
      info.members = info.pairs.map { |value, n| [value, @component_classes[n]] }
      members.each { |c| c.parent = klass }
      @classes << klass
      @unions[info.key] = klass
    end

    def note(text)
      @notes << text unless @notes.include?(text)
    end

    private

    # Removes a null branch from oneOf/anyOf, and single-member wrappers.
    # Returns nil when nothing changed.
    def peel_union(s)
      %w[oneOf anyOf].each do |kw|
        list = s[kw]
        next unless list.is_a?(Array)

        keep = list.reject { |m| null_schema?(m) }
        had_null = keep.size != list.size
        only_trivial = (s.keys - [kw] - TRIVIAL_KEYS).empty?
        if keep.size == 1 && only_trivial
          return { schema: keep.first.is_a?(Hash) ? keep.first : {}, nullable: had_null, again: true }
        elsif keep.empty?
          return { schema: { "type" => "null" }, nullable: true, again: false }
        elsif had_null
          return { schema: s.merge(kw => keep), nullable: true, again: false }
        end
      end
      all_of = s["allOf"]
      if all_of.is_a?(Array) && all_of.size == 1 && (s.keys - ["allOf"] - TRIVIAL_KEYS).empty?
        return { schema: all_of.first, nullable: false, again: true }
      end

      nil
    end
  end
end
