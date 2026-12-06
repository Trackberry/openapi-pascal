# frozen_string_literal: true

require_relative "test_helper"
require_relative "fpc_output"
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

  # The runtime is compiled once per run and its unit files shared: every compile below would
  # otherwise rebuild it into its own output directory.
  def runtime_build
    FpcCompileTest.runtime_build_dir ||= begin
      dir = Dir.mktmpdir("openapi-pascal-runtime")
      at_exit { FileUtils.remove_entry(dir) if File.directory?(dir) }
      File.write(File.join(dir, "Rt.pas"), "program Rt;\nuses OpenApi.Json, OpenApi.Types, OpenApi.Http, OpenApi.Client;\nbegin\nend.\n")
      out, status = Open3.capture2e(fpc, "-MDELPHIUNICODE", "-Sh", "-vewh", "-Fu#{RUNTIME}", "-FE#{dir}", "-FU#{dir}",
                                    File.join(dir, "Rt.pas"))
      assert status.success?, "the runtime does not compile:\n#{out.lines.grep(/Error|Fatal/).first(10).join}"
      assert_empty FpcOutput.problems(out).reject { |l| l.start_with?("Rt.pas") }, "runtime warnings or hints"
      dir
    end
  end

  class << self
    attr_accessor :runtime_build_dir
  end

  # +runtime+ is another copy of the runtime (see the runtime namespace test): compiled with the rest.
  def compile(args, out_dir, runtime: nil, unit_dir: out_dir)
    runtime_args = runtime ? ["-Fu#{runtime}"] : ["-Fu#{runtime_build}", "-Fu#{RUNTIME}"]
    out, status = Open3.capture2e(fpc, "-MDELPHIUNICODE", "-Sh", "-vewh", "-gh", *runtime_args, *args,
                                  "-FE#{out_dir}", "-FU#{unit_dir}")
    assert status.success?, "fpc failed:\n#{out.lines.grep(/Error|Fatal/).first(10).join}"
    # the generated units, the runtime and the probe must all compile without a warning or a hint
    assert_empty FpcOutput.problems(out).first(20), "compiler warnings or hints"
  end

  # Compiles the probe program and every generated unit on its own (a probe rarely uses them all), then runs it.
  def compile_and_run(dir, program, prefix_dirs, runtime: nil)
    File.write(File.join(dir, "Probe.pas"), program)
    build = File.join(dir, "build")
    FileUtils.mkdir_p(build)
    units = prefix_dirs.map { |d| "-Fu#{d}" }
    compile([*units, File.join(dir, "Probe.pas")], build, runtime: runtime)
    prefix_dirs.flat_map { |d| Dir[File.join(d, "*.pas")] }.sort.each do |unit|
      # one unit directory for all: the models unit is compiled once, not once per tag unit
      unit_build = File.join(dir, "build-units")
      FileUtils.mkdir_p(unit_build)
      compile([*units, unit], unit_build, runtime: runtime)
    end
    run_out, run_status = Open3.capture2e(File.join(build, "Probe"))
    assert run_status.success?, "probe failed (#{run_status.exitstatus}): #{run_out}"
    refute_match(/^\s*[1-9]\d* unfreed memory blocks/, run_out, "probe leaked memory (heaptrc):\n#{run_out}")
    run_out.split(/^Heap dump by heaptrc/).first.to_s
  end

  def test_union_fixture_compiles_and_round_trips
    Dir.mktmpdir do |dir|
      gen_dir = File.join(dir, "gen")
      OpenApiPascal::Generator.new(fixture_spec("unions31.json"), unit_prefix: "Shapes").write(gen_dir)
      program = <<~PAS
        program Probe;
        {$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
        uses OpenApi.Json, Shapes.Models;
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

  # FPC reads #233 as a byte in the source code page; the generated literals
  # must name the UTF-16 code unit instead, so non-ASCII names bind.
  def test_non_ascii_names_values_and_discriminators_bind
    ["", "DefaultSystemCodePage := 1252;"].each do |startup|
    Dir.mktmpdir do |dir|
      gen_dir = File.join(dir, "gen")
      OpenApiPascal::Generator.new(fixture_spec("unicode31.json"), unit_prefix: "Uni").write(gen_dir)
      program = <<~PAS
        program Probe;
        {$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
        uses OpenApi.Json, Uni.Models;
        var M: TMenu; N, Back: TJsonNode;
        begin
          #{startup}
          N := TJsonNode.Parse('{"caf\\u00e9":"au lait","size":"cr\\u00e8me",' +
            '"\\u20ac":7,"\\u4e2d":"zh","\\ud83d\\ude00":"smile","toppings":["\\u20ac","\\u4e2d\\ud83d\\ude00"],' +
            '"\\u20ac\\u4e2d":["a\\u00e9"],' +
            '"pastry":{"t\\u00fcp":"\\u00fc","apples":3}}');
          M := TMenu.FromJson(N);
          if not M.HasCaf then Halt(2);
          if M.Caf <> 'au lait' then Halt(3);
          if M.SizeText <> 'cr' + WideChar(232) + 'me' then Halt(4);
          if M.Size <> msCrMe then Halt(5);
          if not (M.Pastry is TStrudel) then Halt(7);
          if M.Unnamed <> 7 then Halt(20);
          if M.Unnamed2 <> 'zh' then Halt(21);
          if M.Unnamed3 <> 'smile' then Halt(22);
          if (Length(M.Toppings) <> 2) or (M.Toppings[0] <> WideChar(8364)) or
            (M.Toppings[1] <> WideChar($4E2D) + WideChar($D83D) + WideChar($DE00)) then Halt(23);
          if (Length(M.Unnamed4) <> 1) or (M.Unnamed4[0] <> 'a' + WideChar(233)) then Halt(24);
          Back := M.ToJson;
          if Back.ToJson <> N.ToJson then begin Writeln(Back.ToJson); Halt(8); end;
          Back.Free; M.Free; N.Free;
          N := TJsonNode.Parse('{"size":"\\ud83d\\ude00 smile"}');
          M := TMenu.FromJson(N);
          if M.Size <> msSmile then Halt(11);
          if M.SizeText <> WideChar($D83D) + WideChar($DE00) + ' smile' then Halt(12);
          M.Free; N.Free;
          N := TJsonNode.Parse('{"t\\u00fcp":"\\u00e9\\ud83d\\ude00","layers":2}');
          M := TMenu.Create;
          M.Pastry := TPastry.FromJson(N);
          if not (M.Pastry is TCroissant) then Halt(9);
          if TCroissant(M.Pastry).Layers <> 2 then Halt(10);
          M.Free; N.Free;
          Writeln('ok');
        end.
      PAS
      assert_equal "ok", compile_and_run(dir, program, [gen_dir]).strip
    end
    end
  end

  # Schemas and members named after RTL and runtime identifiers (Strings, Stream, IntToStr,
  # JsonNode, ...) must not change what the generated bodies refer to.
  def test_names_colliding_with_rtl_and_runtime_identifiers_compile_and_round_trip
    [["T", "TStrings", "TStream", "TJsonNode"], ["X", "XStrings", "XStream", "XJsonNode"]].each do |prefix, strings, stream, json_node|
      Dir.mktmpdir do |dir|
        gen_dir = File.join(dir, "gen")
        OpenApiPascal::Generator.new(fixture_spec("collisions31.json"), unit_prefix: "Col", class_prefix: prefix)
                                .write(gen_dir)
        program = <<~PAS
          program Probe;
          {$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
          uses Classes, OpenApi.Json, Col.Models;
          var S, Back: #{strings}; N, J: OpenApi.Json.TJsonNode; L: TStringList;
          begin
            N := OpenApi.Json.TJsonNode.Parse('{"value":"v","IntToStr":5,"Classes":"c","tags":["a","b"],' +
              '"counts":[1,2],"stream":{"list":{"value":"deep"}},"json":{"payload":{"k":1}},"extra":true}');
            S := #{strings}.FromJson(N);
            if S.IntToStr <> 5 then Halt(2);
            if S.Classes <> 'c' then Halt(3);
            if Length(S.Tags) <> 2 then Halt(4);
            if S.Stream.List.Value <> 'deep' then Halt(5);
            J := S.ToJson;
            if J.ToJson <> N.ToJson then begin Writeln(J.ToJson); Halt(6); end;
            J.Free; S.Free; N.Free;
            L := TStringList.Create;
            L.Free;
            Writeln('ok');
          end.
        PAS
        assert_equal "ok", compile_and_run(dir, program, [gen_dir]).strip
      end
    end
  end

  # Method parameters named like unit qualifiers (openapi, SysUtils, Classes, Contnrs) or the
  # unit's helper routines must not shadow what the method bodies call.
  def test_parameters_named_like_qualifiers_and_helpers_compile
    Dir.mktmpdir do |dir|
      gen_dir = File.join(dir, "gen")
      OpenApiPascal::Generator.new(fixture_spec("shadow31.json"), unit_prefix: "Sh").write(gen_dir)
      program = <<~PAS
        program Probe;
        {$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
        uses SysUtils, OpenApi.Json, OpenApi.Http, OpenApi.Client, Sh.Models, Sh.Api.Things;
        type
          TStub = class(OpenApi.Http.THttpTransport)
          public
            Url: string;
            procedure Execute(Request: OpenApi.Http.THttpRequest; Response: OpenApi.Http.THttpResponse); override;
          end;
        procedure TStub.Execute(Request: OpenApi.Http.THttpRequest; Response: OpenApi.Http.THttpResponse);
        begin
          Url := Request.Url;
          Response.StatusCode := 200;
          Response.Headers.Add('Content-Type', 'application/json');
          Response.Body := OpenApi.Json.StringToUtf8Bytes('{"name":"n"}');
        end;
        var T: TStub; O: OpenApi.Client.TApiClientOptions; C: OpenApi.Client.TApiClientBase; A: TShThingsApi; R: TThing;
          Tags: TArray<string>;
        begin
          T := TStub.Create;
          O := OpenApi.Client.TApiClientOptions.Create;
          O.BaseUrl := 'http://x';
          C := OpenApi.Client.TApiClientBase.Create(O, T, False);
          A := TShThingsApi.Create(C);
          Tags := nil;
          SetLength(Tags, 2); Tags[0] := 'a'; Tags[1] := 'b';
          R := A.GetThing('c', 'o', 5, True, Tags, False, 1.5, 7, 't', 'b', 6, True, 'a', 8, 'dt', 'd', 'hi',
            'h', 'u', 'ol', 'lo');
          if R.Name <> 'n' then Halt(2);
          if Pos('openapi=o', T.Url) = 0 then begin Writeln(T.Url); Halt(3); end;
          R.Free; A.Free; C.Free; O.Free; T.Free;
          Writeln('ok');
        end.
      PAS
      assert_equal "ok", compile_and_run(dir, program, [gen_dir]).strip
    end
  end

  # A property write that raises must not leak the half built node. (The runtime's NewDouble(NaN)
  # cannot be used to provoke it: it crashes on FPC/arm64 instead of raising EJsonError.)
  def test_to_json_frees_the_result_when_a_property_write_raises
    ref = ->(n) { { "$ref" => "#/components/schemas/#{n}" } }
    spec = doc_with({
      "Holder" => { "type" => "object", "properties" => { "name" => { "type" => "string" }, "pet" => ref.call("Pet") } },
      "Pet" => { "oneOf" => [ref.call("Cat"), ref.call("Dog")],
                 "discriminator" => { "propertyName" => "kind",
                                      "mapping" => { "cat" => "#/components/schemas/Cat", "dog" => "#/components/schemas/Dog" } } },
      "Cat" => { "type" => "object", "properties" => { "kind" => { "type" => "string" } } },
      "Dog" => { "type" => "object", "properties" => { "kind" => { "type" => "string" } } }
    }, paths: { "/r" => { "get" => { "operationId" => "list_pets", "tags" => ["R"], "responses" => {
      "200" => { "description" => "ok", "content" => { "application/json" => { "schema" => {
        "type" => "array", "items" => ref.call("Pet") } } } } } } } })
    Dir.mktmpdir do |dir|
      gen_dir = File.join(dir, "gen")
      OpenApiPascal::Generator.new(OpenApiPascal::Spec.new(spec), unit_prefix: "Rd").write(gen_dir)
      program = <<~PAS
        program Probe;
        {$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
        uses
        {$IFDEF FPC}Generics.Collections{$ELSE}System.Generics.Collections{$ENDIF}, OpenApi.Json, Rd.Models;
        type
          TBoomCat = class(TCat)
            function ToJson: TJsonNode; override;
          end;
        function TBoomCat.ToJson: TJsonNode;
        begin
          Result := nil;
          raise EJsonError.Create('boom');
        end;
        var H: THolder; L: TObjectList<TPet>; J: TJsonNode; Raised: Integer;
        begin
          Raised := 0;
          H := THolder.Create;
          H.Name := 'x'; H.Pet := TBoomCat.Create;
          try J := H.ToJson; J.Free; except on EJsonError do Inc(Raised); end;
          H.Free;
          L := TObjectList<TPet>.Create(True);
          L.Add(TCat.Create); L.Add(TBoomCat.Create);
          try J := PetListToJson(L); J.Free; except on EJsonError do Inc(Raised); end;
          L.Free;
          if Raised <> 2 then Halt(2);
          Writeln('ok');
        end.
      PAS
      assert_equal "ok", compile_and_run(dir, program, [gen_dir]).strip
    end
  end

  # Several mapping values per subclass, and allOf inheritance from a base with a discriminator.
  def test_discriminator_mappings_with_several_values_and_allof_inheritance
    Dir.mktmpdir do |dir|
      gen_dir = File.join(dir, "gen")
      OpenApiPascal::Generator.new(fixture_spec("discriminators31.json"), unit_prefix: "Dis").write(gen_dir)
      program = <<~PAS
        program Probe;
        {$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
        uses OpenApi.Json, Dis.Models;
        var Z: TZoo; N, Back: TJsonNode; A: TAnimal;
        begin
          N := TJsonNode.Parse('{"animals":[' +
            '{"kind":"puppy","name":"Rex","tags":["a","b"],"bark":true,"owner":{"name":"Al"}},' +
            '{"kind":"cat","name":"Tom","lives":9},' +
            '{"kind":"Bird","wingspan":1.5},' +
            '{"kind":"dog","name":"Ace","bark":false},' +
            '{"kind":"weird","name":"x","extra":1}],' +
            '"star":{"kind":"cat","lives":3},' +
            '"rides":[{"type":"auto","wheels":4},{"type":"car","wheels":3},{"type":"bike","gears":21}]}');
          Z := TZoo.FromJson(N);
          if not (Z.Animals[0] is TDog) then Halt(2);
          if not (Z.Animals[1] is TCat) then Halt(3);
          if not (Z.Animals[2] is TBird) then Halt(4);
          if not (Z.Animals[3] is TDog) then Halt(5);
          if Z.Animals[4].ClassType <> TAnimal then Halt(6);
          if Z.Animals[0].Name <> 'Rex' then Halt(7);
          if Length(Z.Animals[0].Tags) <> 2 then Halt(8);
          if TDog(Z.Animals[0]).Owner.Name <> 'Al' then Halt(9);
          if TCat(Z.Animals[1]).Lives <> 9 then Halt(10);
          if TCat(Z.Animals[1]).Name <> 'Tom' then Halt(11);
          if Z.Animals[4].AdditionalProperties.Count <> 1 then Halt(12);
          if not (Z.Star is TCat) then Halt(13);
          if not (Z.Rides[0] is TCar) then Halt(14);
          if not (Z.Rides[1] is TCar) then Halt(15);
          if not (Z.Rides[2] is TBike) then Halt(16);
          Back := Z.ToJson;
          if Back.ToJson <> N.ToJson then begin Writeln(Back.ToJson); Halt(17); end;
          Back.Free; Z.Free; N.Free;
          A := TCat.Create;
          A.Kind := 'cat'; A.Name := 'Mia'; TCat(A).Lives := 1;
          Back := A.ToJson;
          if Back.ToJson <> '{"kind":"cat","name":"Mia","lives":1}' then begin Writeln(Back.ToJson); Halt(18); end;
          Back.Free; A.Free;
          Writeln('ok');
        end.
      PAS
      assert_equal "ok", compile_and_run(dir, program, [gen_dir]).strip
    end
  end

  # allOf chains: Base <- Mid <- Leaf, with the discriminator on Base. Leaf derives from Mid, and
  # Base dispatches straight to Leaf.
  def test_allof_chain_round_trips_with_the_most_derived_class
    Dir.mktmpdir do |dir|
      gen_dir = File.join(dir, "gen")
      OpenApiPascal::Generator.new(fixture_spec("chain31.json"), unit_prefix: "Ch").write(gen_dir)
      program = <<~PAS
        program Probe;
        {$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
        uses OpenApi.Json, Ch.Models;
        var H: THolder; N, Back: TJsonNode; B: TBase;
        begin
          N := TJsonNode.Parse('{"items":[{"t":"c","a":"x","m":2,"l":true},{"t":"b","a":"y","m":3},' +
            '{"t":"x","a":"z","s":"w"},{"t":"zzz","a":"q"}],' +
            '"mids":[{"t":"c","a":"x","m":2,"l":true},{"t":"b","m":1}]}');
          H := THolder.FromJson(N);
          if not (H.Items[0] is TLeaf) then Halt(2);
          if not (H.Items[1] is TMid) then Halt(3);
          if H.Items[1].ClassType <> TMid then Halt(4);
          if H.Items[2].ClassType <> TBase then Halt(5);
          if H.Items[3].ClassType <> TBase then Halt(6);
          if TLeaf(H.Items[0]).M <> 2 then Halt(7);
          if not TLeaf(H.Items[0]).L then Halt(8);
          if H.Items[0].A <> 'x' then Halt(9);
          if not TLeaf.InheritsFrom(TMid) then Halt(10);
          if H.Mids.Count <> 2 then Halt(13);
          if not (H.Mids[0] is TLeaf) then Halt(14);
          if H.Mids[1].ClassType <> TMid then Halt(15);
          Back := H.ToJson;
          if Back.ToJson <> N.ToJson then begin Writeln(Back.ToJson); Halt(11); end;
          Back.Free; H.Free; N.Free;
          B := TLeaf.Create;
          B.T := 'c'; TLeaf(B).M := 1; TLeaf(B).L := False;
          Back := B.ToJson;
          if Back.ToJson <> '{"t":"c","m":1,"l":false}' then begin Writeln(Back.ToJson); Halt(12); end;
          Back.Free; B.Free;
          Writeln('ok');
        end.
      PAS
      assert_equal "ok", compile_and_run(dir, program, [gen_dir]).strip
    end
  end

  # Mid has a discriminator of its own below Base's: the same classes whatever order the
  # schemas are in, Base reaches Leaf and Mid dispatches to Leaf too.
  def test_nested_discriminators_in_both_schema_orders
    [false, true].each do |reversed|
      Dir.mktmpdir do |dir|
        gen_dir = File.join(dir, "gen")
        spec = nested_chain_spec(reversed)
        OpenApiPascal::Generator.new(spec, unit_prefix: "Ne").write(gen_dir)
        program = <<~PAS
          program Probe;
          {$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
          uses OpenApi.Json, Ne.Models;
          var H: THolder; N, Back: TJsonNode;
          begin
            N := TJsonNode.Parse('{"items":[{"t":"c","m":2,"l":true},{"t":"b","m":3}],"mids":[{"t":"c","l":false},{"t":"b"}]}');
            H := THolder.FromJson(N);
            if not (H.Items[0] is TLeaf) then Halt(2);
            if H.Items[1].ClassType <> TMid then Halt(3);
            if not (H.Mids[0] is TLeaf) then Halt(4);
            if H.Mids[1].ClassType <> TMid then Halt(5);
            Back := H.ToJson;
            if Back.ToJson <> N.ToJson then begin Writeln(Back.ToJson); Halt(6); end;
            Back.Free; H.Free; N.Free;
            Writeln('ok');
          end.
        PAS
        assert_equal "ok", compile_and_run(dir, program, [gen_dir]).strip
      end
    end
  end

  def nested_chain_spec(reversed)
    src = JSON.parse(File.read(File.join(TestHelper::FIXTURES, "chain31.json")))
    schemas = src["components"]["schemas"]
    schemas.delete("Stray")
    schemas["Base"]["discriminator"]["mapping"].delete("x")
    schemas["Mid"]["discriminator"] = { "propertyName" => "t", "mapping" => { "c" => "#/components/schemas/Leaf" } }
    schemas["Holder"]["properties"]["mids"] = { "type" => "array", "items" => { "$ref" => "#/components/schemas/Mid" } }
    if reversed
      src["components"]["schemas"] = schemas.to_a.reverse.to_h
    end
    OpenApiPascal::Spec.new(src)
  end

  # No schemas, no paths: no empty type sections.
  def test_specs_without_paths_or_schemas_compile
    [[{}, {}], [{ "A" => { "type" => "object", "properties" => { "x" => { "type" => "integer" } } } }, {}]].each do |schemas, paths|
      Dir.mktmpdir do |dir|
        gen_dir = File.join(dir, "gen")
        OpenApiPascal::Generator.new(OpenApiPascal::Spec.new(doc_with(schemas, paths: paths)), unit_prefix: "Em").write(gen_dir)
        program = <<~PAS
          program Probe;
          {$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
          begin
            Writeln('ok');
          end.
        PAS
        assert_equal "ok", compile_and_run(dir, program, [gen_dir]).strip
      end
    end
  end

  # Enums, dates, TObjectList and TArray scalars through a real compile: known and unknown enum
  # values, valid and invalid date-times, exact text round trips, and (heaptrc, see compile_and_run)
  # no leaks when the parent frees its lists.
  def test_enums_dates_lists_and_scalar_arrays_round_trip
    Dir.mktmpdir do |dir|
      gen_dir = File.join(dir, "gen")
      OpenApiPascal::Generator.new(fixture_spec("modern31.json"), unit_prefix: "Mdn").write(gen_dir)
      assert_equal "ok", compile_and_run(dir, round_trip_program, [gen_dir]).strip
    end
  end

  # The runtime under another namespace (the runtime subcommand) and code generated against it:
  # the same probe, with every OpenApi.* unit renamed, compiles without a warning or a hint and runs.
  def test_runtime_namespace_round_trip
    Dir.mktmpdir do |dir|
      gen_dir = File.join(dir, "gen")
      rt_dir = File.join(dir, "rt")
      OpenApiPascal::Generator.new(fixture_spec("modern31.json"), unit_prefix: "Mdn", runtime_namespace: "Acme.Rt").write(gen_dir)
      units = OpenApiPascal::Runtime.copy("Acme.Rt", rt_dir)
      assert_includes units, "Acme.Rt.Json.pas"
      refute_includes units, "OpenApi.Json.pas"
      Dir[File.join(gen_dir, "*.pas"), File.join(rt_dir, "*.pas")].each do |f|
        refute_match(/OpenApi/, File.read(f), "#{File.basename(f)} still names OpenApi")
      end
      program = round_trip_program.gsub("OpenApi.", "Acme.Rt.")
      assert_equal "ok", compile_and_run(dir, program, [gen_dir], runtime: rt_dir).strip
    end
  end

  def round_trip_program
  <<~PAS
      program Probe;
      {$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
      uses
      {$IFDEF FPC}SysUtils, Generics.Collections{$ELSE}System.SysUtils, System.Generics.Collections{$ENDIF},
        OpenApi.Json, OpenApi.Types, Mdn.Models;
      const
        Doc = '{"id":"s1","status":"in_transit","mode":null,"created_at":"2026-03-01T10:30:00+02:00",' +
          '"arrived_at":null,"delivery_date":"2026-02-28","legs":[{"origin":"A","state":"done"},{"origin":"B","state":"teleported"}],' +
          '"tags":["a","b"],"counts":[1,9000000000],"weights":[0.5,2],"flags":[true,false],"extra":1}';
      var
        S, S2: TShipment; N, N2, Back: TJsonNode; Raised: Integer; L: TObjectList<TLeg>; Leg: TLeg;
      begin
        N := TJsonNode.Parse(Doc);
        S := TShipment.FromJson(N);
        if S.Status <> ssInTransit then Halt(2);
        if S.StatusText <> 'in_transit' then Halt(3);
        if not S.ModeIsNull then Halt(4);
        if not S.CreatedAtIsValid then Halt(5);
        if FormatIso8601(S.CreatedAt) <> '2026-03-01T08:30:00Z' then Halt(6);
        if S.CreatedAtText <> '2026-03-01T10:30:00+02:00' then Halt(7);
        if not S.ArrivedAtIsNull then Halt(8);
        if (not S.DeliveryDateIsValid) or (FormatIsoDate(S.DeliveryDate) <> '2026-02-28') then Halt(9);
        if S.Legs.Count <> 2 then Halt(10);
        if S.Legs[0].State <> lsDone then Halt(11);
        if S.Legs[1].State <> lsUnknown then Halt(12);
        if S.Legs[1].StateText <> 'teleported' then Halt(13);
        if (Length(S.Tags) <> 2) or (S.Tags[1] <> 'b') then Halt(14);
        if (Length(S.Counts) <> 2) or (S.Counts[1] <> 9000000000) then Halt(15);
        if (Length(S.Weights) <> 2) or (S.Weights[0] <> 0.5) then Halt(16);
        if (Length(S.Flags) <> 2) or (not S.Flags[0]) or S.Flags[1] then Halt(17);
        Back := S.ToJson;
        // known member order, the +02:00 text, the unknown enum value and the extra member survive
        if Back.ToJson <> N.ToJson then begin Writeln(Back.ToJson); Halt(18); end;
        Back.Free;
        // typed assignment rewrites the text
        S.Status := ssArrived;
        if S.StatusText <> 'arrived' then Halt(19);
        S.CreatedAt := EncodeDate(2026, 4, 5) + EncodeTime(6, 7, 8, 9);
        if S.CreatedAtText <> '2026-04-05T06:07:08.009Z' then Halt(20);
        S.Mode := smAir;
        if S.ModeIsNull or (S.ModeText <> 'air') then Halt(21);
        // an invalid date-time keeps its text and reads as 0
        S.CreatedAtText := 'next tuesday';
        if S.CreatedAtIsValid or (S.CreatedAt <> 0) then Halt(22);
        Back := S.ToJson;
        if Back.Find('created_at').AsString <> 'next tuesday' then Halt(23);
        if Back.Find('status').AsString <> 'arrived' then Halt(24);
        if Back.Find('mode').AsString <> 'air' then Halt(25);
        Back.Free;
        S.ArrivedAtIsNull := False;
        S.ArrivedAt := EncodeDate(2026, 5, 6);
        if not S.ArrivedAtIsValid then Halt(26);
        // the unknown member and a cleared null write nothing (not "")
        S.Status := ssUnknown;
        Back := S.ToJson;
        if Back.Has('status') then Halt(32);
        Back.Free;
        S.ModeIsNull := True;
        S.ModeIsNull := False;
        Back := S.ToJson;
        if Back.Has('mode') then Halt(33);
        Back.Free;
        // a list of objects from something that is not an array is an error
        N2 := TJsonNode.Parse('{}');
        Raised := 0;
        try ShipmentListFromJson(N2); except on EJsonError do Inc(Raised); end;
        N2.Free;
        if Raised <> 1 then Halt(34);
        // the parent owns an assigned list and frees its items (heaptrc reports a leak otherwise)
        L := TObjectList<TLeg>.Create(True);
        Leg := TLeg.Create; Leg.Origin := 'Z'; Leg.State := lsPlanned; L.Add(Leg);
        S.Legs := L;
        S.Legs := L; // assigning the same list again must not free it
        if S.Legs[0].StateText <> 'planned' then Halt(27);
        S2 := TShipment.Create;
        S2.Tags := nil;
        S2.Legs := TObjectList<TLeg>.Create(True);
        S2.Free;
        S.Free;
        // a list built by hand round-trips through the list functions
        L := TObjectList<TLeg>.Create(True);
        Leg := TLeg.Create; Leg.StateText := 'planned'; L.Add(Leg);
        Back := LegListToJson(L);
        if Back.ToJson <> '[{"state":"planned"}]' then begin Writeln(Back.ToJson); Halt(28); end;
        Back.Free;
        L.Free;
        N.Free;
        // an enum helper on its own
        if ShipmentStatusFromText('delayed') <> ssDelayed then Halt(29);
        if ShipmentStatusFromText('nope') <> ssUnknown then Halt(30);
        if ShipmentStatusToText(ssUnknown) <> '' then Halt(31);
        Writeln('ok');
      end.
    PAS
  end

  # Enum and date-time query values reach the URL as their JSON text, the typed list comes back.
  def test_typed_query_parameters_and_list_results_through_a_stub_transport
    Dir.mktmpdir do |dir|
      gen_dir = File.join(dir, "gen")
      OpenApiPascal::Generator.new(fixture_spec("modern31.json"), unit_prefix: "Mdn").write(gen_dir)
      program = <<~PAS
        program Probe;
        {$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
        uses
        {$IFDEF FPC}SysUtils, Generics.Collections{$ELSE}System.SysUtils, System.Generics.Collections{$ENDIF},
          OpenApi.Json, OpenApi.Http, OpenApi.Client, Mdn.Models, Mdn.Api.Shipments;
        type
          TStub = class(THttpTransport)
          public
            Url: string;
            Body: string;
            procedure Execute(Request: THttpRequest; Response: THttpResponse); override;
          end;
        procedure TStub.Execute(Request: THttpRequest; Response: THttpResponse);
        begin
          Url := Request.Url;
          Body := Utf8BytesToString(Request.Body);
          Response.StatusCode := 200;
          Response.Headers.Add('Content-Type', 'application/json');
          Response.Body := StringToUtf8Bytes('[{"id":"a","status":"delayed"},{"id":"b","status":"???"}]');
        end;
        var
          T: TStub; O: TApiClientOptions; C: TApiClientBase; A: TMdnShipmentsApi;
          P: TListShipmentsParams; R: TObjectList<TShipment>; Modes: TArray<string>; Raised: Integer;
        begin
          T := TStub.Create;
          O := TApiClientOptions.Create;
          O.BaseUrl := 'http://x';
          C := TApiClientBase.Create(O, T, False);
          A := TMdnShipmentsApi.Create(C);
          P := TListShipmentsParams.Create;
          P.Status := ssDelayed;
          P.Day := EncodeDate(2026, 3, 1);
          Modes := nil;
          SetLength(Modes, 2); Modes[0] := 'sea'; Modes[1] := 'air';
          P.Modes := Modes;
          R := A.ListShipments(EncodeDate(2026, 3, 1) + EncodeTime(8, 30, 0, 0), P);
          if T.Url <> 'http://x/shipments?since=2026-03-01T08%3A30%3A00Z&status=delayed&modes=sea&modes=air&day=2026-03-01' then
          begin Writeln(T.Url); Halt(2); end;
          if (R.Count <> 2) or (R[0].Status <> ssDelayed) or (R[1].Status <> ssUnknown) or (R[1].StatusText <> '???') then Halt(3);
          R.Free;
          P.Free;
          A.GetByStatus(ssArrived);
          Raised := 0;
          try A.GetByStatus(ssUnknown); except on EArgumentException do Inc(Raised); end;
          if Raised <> 1 then Halt(6);
          if T.Url <> 'http://x/shipments/arrived' then begin Writeln(T.Url); Halt(4); end;
          R := TObjectList<TShipment>.Create(True);
          R.Add(TShipment.Create);
          R[0].Id := 'q';
          A.ReplaceShipments(R);
          if T.Body <> '[{"id":"q"}]' then begin Writeln(T.Body); Halt(5); end;
          R.Free;
          A.Free; C.Free; O.Free; T.Free;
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
        uses OpenApi.Json, Mini.Models;
        var P: TNewPet; J: TJsonNode;
        begin
          P := TNewPet.Create;
          P.Name := 'Rex'; P.NickNameIsNull := True; P.Status := psOnHold;
          J := P.ToJson;
          Writeln(J.ToJson);
          J.Free;
          P.Free;
        end.
      PAS
      assert_equal '{"name":"Rex","nick_name":null,"status":"on-hold"}', compile_and_run(dir, program, [gen_dir]).strip
    end
  end

  def test_trackberry_spec_compiles
    path = TRACKBERRY_SPEC
    assert File.exist?(path), "Trackberry spec not found at #{path}"
    Dir.mktmpdir do |dir|
      gen_dir = File.join(dir, "gen")
      OpenApiPascal::Generator.new(OpenApiPascal::Spec.load_file(path), unit_prefix: "Trackberry").write(gen_dir)
      program = <<~PAS
        program Probe;
        {$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
        uses OpenApi.Json, Trackberry.Models;
        var S: TShipment; N, J: TJsonNode;
        begin
          N := TJsonNode.Parse('{"id":"shp_1","vessel_tracking":null,"extra":1}');
          S := TShipment.FromJson(N);
          if not S.VesselTrackingIsNull then Halt(2);
          J := S.ToJson;
          Writeln(J.ToJson);
          J.Free; S.Free; N.Free;
        end.
      PAS
      assert_equal '{"id":"shp_1","vessel_tracking":null,"extra":1}', compile_and_run(dir, program, [gen_dir]).strip
    end
  end
end
