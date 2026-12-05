# frozen_string_literal: true

require "set"

module OpenApiPascal
  # Unit-qualified names of every RTL and runtime identifier the generated code
  # uses. A generated class named after one of them (TStrings, TList, ...) or a
  # property named IntToStr must never change what a reference means, so the
  # generated code never relies on the unqualified name. FPC and Delphi both
  # accept Unit.Identifier (also for dotted unit names).
  module Q
    NODE = "OpenApi.Json.TJsonNode"
    STRING_LIST = "Classes.TStringList"
    STRINGS = "Classes.TStrings"
    OBJECT_LIST = "Contnrs.TObjectList"
    BYTES = "SysUtils.TBytes"
    INT64_ARRAY = "OpenApi.Types.TInt64Array"
    DOUBLE_ARRAY = "OpenApi.Types.TDoubleArray"
    BOOLEAN_ARRAY = "OpenApi.Types.TBooleanArray"
    HEADERS = "OpenApi.Http.THttpHeaders"
    RESPONSE = "OpenApi.Http.THttpResponse"
    CLIENT = "OpenApi.Client.TApiClientBase"
    QUERY = "OpenApi.Client.TQueryBuilder"
    ENCODE_SEGMENT = "OpenApi.Client.EncodePathSegment"
    INT_TO_STR = "SysUtils.IntToStr"
    DOUBLE_TO_TEXT = "OpenApi.Types.FormatDoubleInvariant"

    # First identifiers of the qualified names above. A class member with one of
    # these names would hide the unit inside the class's own methods.
    UNITS = %w[SysUtils Classes Contnrs OpenApi].freeze

    # Helper routines the generated units define themselves and call unqualified.
    HELPERS = %w[
      IsKnownMember JsonToStringList StringListToJson JsonToInt64Array Int64ArrayToJson
      JsonToDoubleArray DoubleArrayToJson JsonToBooleanArray BooleanArrayToJson
      ApiBoolToText ApiDoubleToText ApiJoinValues
    ].freeze

    MEMBER_RESERVED = (UNITS + HELPERS).map(&:downcase).to_set.freeze

    module_function

    # TJsonKind member, e.g. kind(:object) => "OpenApi.Json.jkObject".
    def kind(name)
      "OpenApi.Json.jk#{name.to_s.capitalize}"
    end
  end
end
