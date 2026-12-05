# frozen_string_literal: true

require_relative "test_helper"

# Generates the real Trackberry spec when it is available (it lives in another repository).
class TrackberrySpecTest < Minitest::Test
  include TestHelper

  SPEC_PATH = ENV.fetch("TRACKBERRY_OPENAPI", "/Users/edouard/code/trackberry-delphi/openapi/openapi.json")

  def setup
    skip "Trackberry spec not found at #{SPEC_PATH} (set TRACKBERRY_OPENAPI)" unless File.exist?(SPEC_PATH)
    @spec = OpenApiPascal::Spec.load_file(SPEC_PATH)
    @models, @api, @gen = generate(@spec, unit_prefix: "Trackberry")
  end

  def test_both_units_are_produced
    assert_has @models, "unit Trackberry.Models;"
    assert_has @api, "unit Trackberry.Api;"
    assert_has @models, "TrackberryApiVersion = '#{@spec.info['version']}';"
  end

  def test_every_schema_has_a_class
    @spec.components("schemas").each_key do |name|
      pascal = OpenApiPascal::Naming.pascal(name)
      assert_match(/^  T#{pascal}\d* = class(\(|;)/, @models, "no class for schema #{name}")
    end
  end

  def test_every_non_multipart_operation_has_a_method
    ops = @spec.paths.values.flat_map { |item| item.select { |k, _| %w[get put post patch delete].include?(k) }.values }
    skipped = @gen.skipped_operations.map(&:id)
    ops.each do |op|
      name = OpenApiPascal::Naming.pascal(op["operationId"])
      next if skipped.include?(op["operationId"])

      assert_match(/^function T\w+Api\.#{name}\(|^procedure T\w+Api\.#{name}[(;]|^function T\w+Api\.#{name}[:;]/, @api, "no method #{name}")
    end
    assert_equal %w[replace_document upload_document], skipped.sort
  end

  def test_tags_map_to_api_classes
    assert_has @api, "  TTrackberryErpSandboxApi = class"
    assert_has @api, "  TTrackberryShipmentsApi = class"
  end

  def test_lines_stay_far_below_the_old_delphi_limit
    assert_operator [@models, @api].flat_map { |s| s.lines.map(&:length) }.max, :<, 400
  end

  def test_identifiers_are_unique_case_insensitively_per_class
    @models.scan(/^  (T\w+) = class\([\w.]+\)\n(.*?)^  end;/m).each do |name, body|
      props = body.scan(/^    property (\w+)[:\[]/).flatten.map(&:downcase)
      dupes = props.group_by(&:itself).select { |_, v| v.size > 1 }.keys
      assert_empty dupes, "#{name} has duplicate property names #{dupes}"
    end
  end

  def test_unions_with_discriminators_become_classes
    assert_has @models, "  TEmailPreviewOrEmailReceipt = class(TObject)"
    assert_has @models, "  TEmailPreview = class(TEmailPreviewOrEmailReceipt)"
    assert_has @models, "  TErpConsignmentLineOrErpConsignmentGroup = class(TObject)"
    assert_has @api, "TEmailPreviewOrEmailReceipt;"
  end

  def test_nullable_refs_and_all_of_responses
    assert_has class_decl(@models, "TShipment"), "property VesselTrackingIsNull: Boolean"
    assert_has @models, "  TTrackShipmentResponse = class(TObject)"
    assert_has class_decl(@models, "TTrackShipmentResponse"), "property TrackingStarted: Boolean"
    assert_has class_decl(@models, "TTrackShipmentResponse"), "property Reference: string"
  end

  def test_only_free_form_values_degrade_to_raw_json
    refute_match(/union without usable discriminator/, @gen.notes.join("\n"))
    refute_match(/#{Regexp.escape('Error.')}/, @gen.notes.join("\n"))
  end
end
