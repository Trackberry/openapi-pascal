# frozen_string_literal: true

require "set"

module OpenApiPascal
  # Identifier rules: PascalCase conversion, reserved words, TObject members and
  # case-insensitive collision handling (Pascal is case-insensitive).
  module Naming
    # The words Pascal reserves outright (Delphi and FPC reject them as a unit name segment too).
    KEYWORDS = %w[
      and array as asm begin case class const constructor destructor dispinterface div do downto
      else end except exports file finalization finally for function goto if implementation in
      inherited initialization inline interface is label library mod nil not object of or out
      packed procedure program property raise record repeat resourcestring set shl shr string
      then threadvar to try type unit until uses var while with xor
    ].to_set.freeze

    RESERVED_WORDS = %w[
      and array as asm begin case class const constructor destructor dispinterface div do downto
      else end except exports file finalization finally for function goto if implementation in
      inherited initialization inline interface is label library mod nil not object of or out
      packed procedure program property raise record repeat resourcestring set shl shr string
      then threadvar to try type unit until uses var while with xor
      absolute abstract on operator dispose exit false true new self result
      private protected public published strict default index message read write stored
      override virtual overload reintroduce forward static helper
      integer int64 double boolean char byte word real single extended pointer variant
      widestring ansistring unicodestring tobject tclass
    ].to_set.freeze

    # Members every generated class already has (TObject plus the generated API).
    CLASS_MEMBERS = %w[
      Free Create Destroy ClassName ClassNameIs ClassType ClassParent ClassInfo InstanceSize
      InheritsFrom MethodAddress MethodName FieldAddress GetInterface GetInterfaceEntry
      GetInterfaceTable UnitName UnitScope SafeCallException AfterConstruction BeforeDestruction
      Dispatch DefaultHandler NewInstance FreeInstance ToString Equals GetHashCode Hash
      CleanupInstance QualifiedClassName InitInstance DisposeOf Initialize FromJson ToJson
      AdditionalProperties
    ].map(&:downcase).to_set.freeze

    module_function

    def keyword?(name)
      KEYWORDS.include?(name.downcase)
    end

    def reserved_word?(name)
      RESERVED_WORDS.include?(name.downcase)
    end

    def class_member?(name)
      CLASS_MEMBERS.include?(name.downcase)
    end

    # "in_transit" -> "InTransit", "routeSegments" -> "RouteSegments",
    # "ERP sandbox" -> "ErpSandbox", "Trackberry-Version" -> "TrackberryVersion".
    # A leading digit gets an "N" prefix.
    def pascal(text)
      words = text.to_s
                  .gsub(/([a-z0-9])([A-Z])/, '\1 \2')
                  .gsub(/([A-Z]+)([A-Z][a-z])/, '\1 \2')
                  .split(/[^A-Za-z0-9]+/)
                  .reject(&:empty?)
      out = words.map { |w| w.match?(/\A[A-Z0-9]+\z/) ? w.capitalize : w[0].upcase + w[1..] }.join
      out = "Unnamed" if out.empty?
      out = "N#{out}" if out.match?(/\A\d/)
      out
    end

    # Hands out identifiers that are unique case-insensitively within one scope.
    # Reserved words (and, with +members+, the TObject/generated members) get a
    # trailing underscore; remaining clashes get a numeric suffix (2, 3, ...).
    class Scope
      # +shadow+ is a Scope of global names (types, constants) that a name here must not hide.
      # +reserved+ keeps the unit qualifiers and helper routine names (Q::MEMBER_RESERVED)
      # out of a scope whose names method bodies can see (method parameters, locals).
      def initialize(members: false, taken: [], type_prefix: nil, reserved: false, shadow: nil)
        @members = members
        @reserved = reserved
        @shadow = shadow
        @type_prefix = type_prefix.to_s.empty? ? nil : /\A#{Regexp.escape(type_prefix.to_s)}[A-Z]/
        @used = Set.new(taken.map(&:downcase))
      end

      # A copy that starts with the same names (a subclass scope).
      def fork
        copy = dup
        copy.instance_variable_set(:@used, @used.dup)
        copy
      end

      def taken?(name)
        @used.include?(name.downcase)
      end

      def reserve(name)
        @used << name.downcase
        name
      end

      MAX_LENGTH = 120

      # Names a class member must not take: they would hide something the
      # generated method bodies refer to by its plain name (TObject members, the
      # unit qualifiers of Q, the unit's own helper routines, generated types).
      def member_reserved?(name)
        Naming.class_member?(name) || Q.member_reserved?(name) ||
          (@type_prefix && name.match?(@type_prefix))
      end

      def claim(base)
        base = base.to_s[0, MAX_LENGTH]
        candidate = base
        candidate += "_" if Naming.reserved_word?(candidate) || (@members && member_reserved?(candidate)) ||
                     (@reserved && Q.member_reserved?(candidate)) ||
                     (@shadow && @shadow.taken?(candidate))
        stem = candidate
        n = 2
        while @used.include?(candidate.downcase)
          candidate = "#{stem}#{n}"
          n += 1
        end
        @used << candidate.downcase
        candidate
      end
    end
  end
end
