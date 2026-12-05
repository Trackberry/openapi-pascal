# frozen_string_literal: true

require_relative "test_helper"

class ApiTest < Minitest::Test
  include TestHelper

  def setup
    @models, @api, @gen = generate(fixture_spec("mini30.yaml"))
  end

  def test_unit_uses_runtime_units_and_models
    assert_has @api, "unit Demo.Api;"
    assert_has @api, "uses\n  SysUtils, Classes, OpenApi.Json, OpenApi.Types, OpenApi.Http, OpenApi.Client, Demo.Models;"
  end

  def test_one_api_class_per_first_tag
    assert_has @api, "  TDemoPetsApi = class\n"
    assert_has @api, "  TDemoErpSandboxApi = class\n"
    assert_has @api, "constructor Create(AClient: OpenApi.Client.TApiClientBase);"
    assert_has @api, "property Client: OpenApi.Client.TApiClientBase read FClient;"
  end

  def test_method_names_come_from_operation_ids
    decl = class_decl_plain(@api, "TDemoPetsApi")
    %w[ListPets CreatePet GetPet DeletePet DownloadPhoto ReplaceNotes].each { |name| assert_has decl, " #{name}(" }
  end

  def test_path_parameters_are_positional_and_encoded
    assert_has @api, "function GetPet(const PetId: string): TPet;"
    impl = method_impl(@api, "function TDemoPetsApi.GetPet")
    assert_has impl, "LPath := '/pets/' + OpenApi.Client.EncodePathSegment(PetId);"
  end

  def test_integer_path_parameter_is_int64
    assert_has @api, "procedure DeletePet(PetId: Int64);"
    impl = method_impl(@api, "procedure TDemoPetsApi.DeletePet")
    assert_has impl, "OpenApi.Client.EncodePathSegment(SysUtils.IntToStr(PetId))"
  end

  def test_no_content_response_is_a_procedure
    impl = method_impl(@api, "procedure TDemoPetsApi.DeletePet")
    assert_has impl, "FClient.Send('DELETE', LPath, nil, nil).Free;"
  end

  def test_optional_query_params_live_in_a_params_class
    decl = params_decl(@api, "TListPetsParams")
    assert_has decl, "property Limit: Int64 read FLimit write SetLimit;"
    assert_has decl, "property HasLimit: Boolean"
    assert_has decl, "property Status: string read"
    assert_has decl, "property Tag: OpenApi.Types.TStringArray read FTag write SetTag;"
    assert_has decl, "property OnlyMine: Boolean read"
    assert_has decl, "property MinWeight: Double read"
    assert_has @api, "function ListPets(Params: TListPetsParams = nil): TListPetsResponse;"
  end

  def test_query_values_are_added_with_the_right_builder_call
    impl = method_impl(@api, "function TDemoPetsApi.ListPets")
    assert_has impl, "LQuery.AddInt64('limit', Params.Limit);"
    assert_has impl, "LQuery.Add('status', Params.Status);"
    assert_has impl, "LQuery.Add('tag', ApiJoinValues(Params.Tag, ','));" # form, explode false
    assert_has impl, "LQuery.AddArray('colour', Params.Colour);" # form, exploded by default
    assert_has impl, "LQuery.AddBoolean('only_mine', Params.OnlyMine);"
    assert_has impl, "LPath := LPath + string(LQuery.ToString);"
  end

  def test_header_params_go_into_extra_headers
    decl = params_decl(@api, "TListPetsParams")
    assert_has decl, "property IdempotencyKey: string read"
    assert_has decl, "property TrackberryVersion: string read"
    impl = method_impl(@api, "function TDemoPetsApi.ListPets")
    assert_has impl, "LExtra.SetValue('Idempotency-Key', Params.IdempotencyKey);"
    assert_has impl, "LExtra.SetValue('Trackberry-Version', Params.TrackberryVersion);"
    assert_has impl, "FClient.SendJson('GET', LPath, nil, LExtra);"
  end

  def test_json_body_is_the_model_and_the_caller_keeps_it
    assert_has @api, "function CreatePet(Body: TNewPet; Params: TCreatePetParams = nil): TPet;"
    impl = method_impl(@api, "function TDemoPetsApi.CreatePet")
    assert_has impl, "LBody := Body.ToJson;"
    assert_has impl, "LBody.Free;"
    refute_match(/(?<!L)Body\.Free/, impl)
  end

  def test_non_object_body_is_raw_json
    assert_has @api, "function ReplaceNotes(const PetId: string; Body: OpenApi.Json.TJsonNode = nil): OpenApi.Json.TJsonNode;"
    assert_has method_impl(@api, "function TDemoPetsApi.ReplaceNotes"), "FClient.SendJson('PUT', LPath, Body, nil)"
  end

  def test_201_response_is_used_when_there_is_no_200
    assert_has @api, ": TPet;"
    assert_has method_impl(@api, "function TDemoPetsApi.CreatePet"), "Result := TPet.FromJson(LJson);"
  end

  def test_binary_response_returns_bytes
    assert_has @api, "function DownloadPhoto(const PetId: string): SysUtils.TBytes;"
    impl = method_impl(@api, "function TDemoPetsApi.DownloadPhoto")
    assert_has impl, "Result := LResp.Body;"
    assert_has impl, "LResp.Free;"
  end

  def test_binary_and_text_results_ask_for_their_own_media_type
    photo = method_impl(@api, "function TDemoPetsApi.DownloadPhoto")
    assert_has photo, "LExtra := OpenApi.Http.THttpHeaders.Create;"
    assert_match(/LExtra\.SetValue\('Accept', '(image|application)\/[a-z.+-]+'\);/, photo)
    assert_has photo, "LExtra.Free;"
    reset = method_impl(@api, "function TDemoErpSandboxApi.ResetSandbox")
    assert_has reset, "LExtra.SetValue('Accept', 'text/csv');"
    assert_has reset, "FClient.Send('POST', LPath, nil, LExtra)"
  end

  def test_json_results_leave_accept_to_the_runtime
    refute_has method_impl(@api, "function TDemoPetsApi.CreatePet"), "'Accept'"
  end

  def test_several_response_media_types_are_all_accepted
    spec = doc_with({}, paths: { "/f" => { "get" => { "operationId" => "get_file", "tags" => ["F"],
      "parameters" => [{ "name" => "X-Mode", "in" => "header", "required" => true, "schema" => { "type" => "string" }}],
      "responses" => { "200" => { "description" => "ok", "content" => {
        "application/pdf" => { "schema" => { "type" => "string", "format" => "binary" } },
        "image/png" => { "schema" => { "type" => "string", "format" => "binary" } } } } } } } })
    _models, api, = generate(spec)
    impl = method_impl(api, "function TDemoFApi.GetFile")
    assert_has impl, "LExtra.SetValue('Accept', 'application/pdf, image/png');"
    assert_has impl, "LExtra.SetValue('X-Mode', XMode);"
    assert_equal 1, impl.scan("LExtra := ").size
  end

  def test_text_response_returns_string
    assert_has @api, "function ResetSandbox: string;"
  end

  def test_multipart_operations_are_skipped_and_listed_at_the_top
    top = @api.lines.first(8).join
    assert_has top, "PUT /pets/{pet_id}/photo (upload_photo): request body multipart/form-data is not supported"
    refute_has class_decl_plain(@api, "TDemoPetsApi"), "UploadPhoto"
    assert_equal ["upload_photo"], @gen.skipped_operations.map(&:id)
  end

  def test_params_class_holds_arrays_by_value
    refute_has @api, "TListPetsParams.Destroy"
    assert_has method_impl(@api, "procedure TListPetsParams.SetTag"), "FHasTag := True;"
    assert_has method_impl(@api, "function TDemoPetsApi.ListPets"), "LQuery.AddArray('colour', Params.Colour);"
  end

  def test_refs_to_parameters_responses_and_request_bodies_resolve
    spec = {
      "openapi" => "3.0.3", "info" => { "title" => "R", "version" => "9" },
      "paths" => {
        "/things/{id}" => {
          "parameters" => [{ "$ref" => "#/components/parameters/ThingId" }],
          "post" => {
            "operationId" => "makeThing", "tags" => ["Things"],
            "requestBody" => { "$ref" => "#/components/requestBodies/ThingBody" },
            "responses" => { "200" => { "$ref" => "#/components/responses/ThingOk" } }
          }
        }
      },
      "components" => {
        "parameters" => { "ThingId" => { "name" => "id", "in" => "path", "required" => true, "schema" => { "type" => "string" } } },
        "requestBodies" => { "ThingBody" => { "content" => { "application/json" => { "schema" => { "$ref" => "#/components/schemas/Thing" } } } } },
        "responses" => { "ThingOk" => { "description" => "ok", "content" => { "application/json" => { "schema" => { "$ref" => "#/components/schemas/Thing" } } } } },
        "schemas" => { "Thing" => { "type" => "object", "properties" => { "a" => { "type" => "string" } } } }
      }
    }
    _, api, = generate(spec)
    assert_has api, "function MakeThing(const Id: string; Body: TThing = nil): TThing;" # body not marked required
    assert_has api, "'/things/' + OpenApi.Client.EncodePathSegment(Id)"
  end

  def test_required_body_has_no_default
    spec = {
      "openapi" => "3.1.0", "info" => { "title" => "R", "version" => "1" },
      "paths" => { "/x" => { "post" => { "operationId" => "post_x", "tags" => ["X"],
        "requestBody" => { "required" => true, "content" => { "application/json" => { "schema" => { "$ref" => "#/components/schemas/Thing" } } } },
        "responses" => { "200" => { "description" => "ok", "content" => { "application/json" => { "schema" => { "$ref" => "#/components/schemas/Thing" } } } },
                         "201" => { "description" => "created", "content" => { "application/json" => { "schema" => { "type" => "object", "properties" => { "z" => { "type" => "string" } } } } } } } } } },
      "components" => { "schemas" => { "Thing" => { "type" => "object", "properties" => { "a" => { "type" => "string" } } } } }
    }
    _, api, = generate(spec)
    assert_has api, "function PostX(Body: TThing): TThing;" # 200 wins over 201
  end

  def test_required_query_and_header_params_are_positional
    spec = {
      "openapi" => "3.1.0", "info" => { "title" => "R", "version" => "1" },
      "paths" => { "/x/{a}/{b}" => { "get" => { "operationId" => "get_x", "tags" => ["X"],
        "parameters" => [
          { "name" => "b", "in" => "path", "required" => true, "schema" => { "type" => "integer" } },
          { "name" => "a", "in" => "path", "required" => true, "schema" => { "type" => "string" } },
          { "name" => "since", "in" => "query", "required" => true, "schema" => { "type" => "string", "format" => "date" } },
          { "name" => "Idempotency-Key", "in" => "header", "required" => true, "schema" => { "type" => "string" } }
        ],
        "responses" => { "204" => { "description" => "none" } } } } },
      "components" => { "schemas" => {} }
    }
    _, api, = generate(spec)
    assert_has api, "procedure GetX(const A: string; B: Int64; const Since: string; const IdempotencyKey: string);"
    impl = method_impl(api, "procedure TDemoXApi.GetX")
    assert_has impl, "'/x/' + OpenApi.Client.EncodePathSegment(A) + '/' + OpenApi.Client.EncodePathSegment(SysUtils.IntToStr(B))"
    assert_has impl, "LQuery.Add('since', Since);"
    assert_has impl, "LExtra.SetValue('Idempotency-Key', IdempotencyKey);"
  end

  def test_untagged_operations_go_to_default_api
    spec = doc_with({}, paths: { "/ping" => { "get" => { "operationId" => "ping", "responses" => { "204" => { "description" => "ok" } } } } })
    _, api, = generate(spec)
    assert_has api, "TDemoDefaultApi = class"
  end

  def test_long_parameter_lists_are_wrapped
    params = (1..30).map { |i| { "name" => "param_number_#{i}", "in" => "query", "required" => true, "schema" => { "type" => "string" } } }
    spec = doc_with({}, paths: { "/long" => { "get" => { "operationId" => "long_one", "tags" => ["L"], "parameters" => params,
                                                          "responses" => { "204" => { "description" => "ok" } } } } })
    _, api, = generate(spec)
    assert_operator api.lines.map(&:length).max, :<, 130
    assert_has api, "procedure LongOne(const ParamNumber1: string;\n      const ParamNumber2: string;"
  end

  private

  def class_decl_plain(source, name)
    source[/^  #{Regexp.escape(name)} = class\n.*?^  end;/m] or flunk("no declaration of #{name}")
  end

  def params_decl(source, name)
    class_decl_plain(source, name)
  end
end
