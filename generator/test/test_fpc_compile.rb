# frozen_string_literal: true

require_relative "test_helper"
require "tmpdir"
require "open3"
require "fileutils"

# Compiles generated units with Free Pascal against the runtime units and runs a
# round trip. Skipped when fpc or the runtime directory is not available.
#   OPENAPI_PASCAL_RUNTIME  directory with OpenApi.Json.pas etc. (default: <repo>/runtime)
#   FPC                     the compiler (default: fpc on PATH, then /opt/homebrew/bin/fpc)
class FpcCompileTest < Minitest::Test
  include TestHelper

  REPO = File.expand_path("../..", __dir__)
  RUNTIME = ENV.fetch("OPENAPI_PASCAL_RUNTIME", File.join(REPO, "runtime"))

  def fpc
    @fpc ||= [ENV["FPC"], "/opt/homebrew/bin/fpc", *ENV["PATH"].to_s.split(":").map { |d| File.join(d, "fpc") }]
             .compact.find { |path| File.executable?(path) }
  end

  def setup
    skip "fpc not found" unless fpc
    skip "runtime units not found in #{RUNTIME}" unless File.exist?(File.join(RUNTIME, "OpenApi.Json.pas")) &&
                                                          File.exist?(File.join(RUNTIME, "OpenApi.Client.pas"))
  end

  def compile_and_run(dir, program, prefix_dirs)
    File.write(File.join(dir, "Probe.pas"), program)
    build = File.join(dir, "build")
    FileUtils.mkdir_p(build)
    args = [fpc, "-MDELPHIUNICODE", "-Fu#{RUNTIME}", *prefix_dirs.map { |d| "-Fu#{d}" }, "-FE#{build}", "-FU#{build}",
            File.join(dir, "Probe.pas")]
    out, status = Open3.capture2e(*args)
    assert status.success?, "fpc failed:\n#{out.lines.grep(/Error|Fatal/).first(10).join}"
    run_out, run_status = Open3.capture2e(File.join(build, "Probe"))
    assert run_status.success?, "probe failed (#{run_status.exitstatus}): #{run_out}"
    run_out
  end

  def test_union_fixture_compiles_and_round_trips
    Dir.mktmpdir do |dir|
      gen_dir = File.join(dir, "gen")
      OpenApiPascal::Generator.new(fixture_spec("unions31.json"), unit_prefix: "Shapes").write(gen_dir)
      program = <<~PAS
        program Probe;
        {$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
        uses SysUtils, OpenApi.Json, Shapes.Models, Shapes.Api;
        var D: TDrawing; N, Back: TJsonNode;
        begin
          N := TJsonNode.Parse('{"shapes":[{"kind":"round","radius":1.5},{"kind":"boxy","side":2},{"kind":"weird","x":1}],' +
            '"background":null,"extra":"x","root":{"value":null,"children":[{"value":3}],"unknown":true}}');
          D := TDrawing.FromJson(N);
          if not (D.Shapes[0] is TCircle) then Halt(2);
          if not (D.Shapes[1] is TSquare) then Halt(3);
          if D.Shapes[2].ClassType <> TCircleOrSquare then Halt(4);
          if not D.BackgroundIsNull then Halt(5);
          if not D.Root.Children[0].HasValue then Halt(6);
          Back := D.ToJson;
          if Back.ToJson <> N.ToJson then begin Writeln(Back.ToJson); Halt(7); end;
          Back.Free; D.Free; N.Free;
          Writeln('ok');
        end.
      PAS
      assert_equal "ok", compile_and_run(dir, program, [gen_dir]).strip
    end
  end

  def test_mini_fixture_compiles
    Dir.mktmpdir do |dir|
      gen_dir = File.join(dir, "gen")
      OpenApiPascal::Generator.new(fixture_spec("mini30.yaml"), unit_prefix: "Mini").write(gen_dir)
      program = <<~PAS
        program Probe;
        {$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
        uses SysUtils, OpenApi.Json, Mini.Models, Mini.Api;
        var P: TNewPet;
        begin
          P := TNewPet.Create;
          P.Name := 'Rex'; P.NickNameIsNull := True; P.Status := NewPetStatusOnHold;
          Writeln(P.ToJson.ToJson);
          P.Free;
        end.
      PAS
      assert_equal '{"name":"Rex","nick_name":null,"status":"on-hold"}', compile_and_run(dir, program, [gen_dir]).strip
    end
  end

  def test_trackberry_spec_compiles
    path = TrackberrySpecPath.value
    skip "Trackberry spec not found" unless File.exist?(path)
    Dir.mktmpdir do |dir|
      gen_dir = File.join(dir, "gen")
      OpenApiPascal::Generator.new(OpenApiPascal::Spec.load_file(path), unit_prefix: "Trackberry").write(gen_dir)
      program = <<~PAS
        program Probe;
        {$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
        uses SysUtils, OpenApi.Json, Trackberry.Models, Trackberry.Api;
        var S: TShipment;
        begin
          S := TShipment.FromJson(TJsonNode.Parse('{"id":"shp_1","vessel_tracking":null,"extra":1}'));
          if not S.VesselTrackingIsNull then Halt(2);
          Writeln(S.ToJson.ToJson);
          S.Free;
        end.
      PAS
      assert_equal '{"id":"shp_1","vessel_tracking":null,"extra":1}', compile_and_run(dir, program, [gen_dir]).strip
    end
  end

  module TrackberrySpecPath
    def self.value
      ENV.fetch("TRACKBERRY_OPENAPI", "/Users/edouard/code/trackberry-delphi/openapi/openapi.json")
    end
  end
end
