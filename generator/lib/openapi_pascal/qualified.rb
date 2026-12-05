# frozen_string_literal: true

require "set"

module OpenApiPascal
  # Names the generated code refers to, and the names that must therefore stay out
  # of the way of generated identifiers.
  #
  # Runtime identifiers (OpenApi.Json.TJsonNode, OpenApi.Client.EncodePathSegment, ...) are always
  # written with their unit name: those names are the same on Delphi and Free Pascal. RTL
  # identifiers are not qualified, because the unit names differ between the compilers
  # (System.SysUtils on Delphi, SysUtils on FPC). The few the generated code uses unqualified
  # (RTL_NAMES) are reserved instead: no generated type, member, parameter or constant takes one of them.
  module Q
    NODE = "OpenApi.Json.TJsonNode"
    HEADERS = "OpenApi.Http.THttpHeaders"
    RESPONSE = "OpenApi.Http.THttpResponse"
    CLIENT = "OpenApi.Client.TApiClientBase"
    QUERY = "OpenApi.Client.TQueryBuilder"
    ENCODE_SEGMENT = "OpenApi.Client.EncodePathSegment"
    TYPES = "OpenApi.Types"
    IS_KNOWN_MEMBER = "OpenApi.Json.IsKnownMember"

    # RTL types and routines that generated declarations and bodies use unqualified.
    RTL_NAMES = %w[
      TObject TObjectList TArray TBytes TDateTime TDate
      Low High Succ Length SetLength Trunc WideChar EArgumentException
    ].freeze

    # First identifiers of the qualified names above. A class member with this name would hide
    # the unit inside the class's own methods.
    UNITS = %w[OpenApi].freeze

    MEMBER_RESERVED = (UNITS + RTL_NAMES).map(&:downcase).to_set.freeze

    module_function

    # TJsonKind member, e.g. kind(:object) => "OpenApi.Json.jkObject".
    def kind(name)
      "OpenApi.Json.jk#{name.to_s.capitalize}"
    end
  end
end
