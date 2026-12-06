{$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
program RuntimeTests;

{$IFNDEF FPC}{$APPTYPE CONSOLE}{$ENDIF}

uses
  SysUtils,
  TestHarness,
  TestJson,
  TestHash,
  TestTypes,
  TestHttp,
  TestClient;

begin
{$IFDEF FPC}
  // OPENAPI_PASCAL_TEST_CP=1252 simulates a Windows system code page: a TStringList or
  // AnsiString on the way would turn non-ANSI characters into '?'.
  if GetEnvironmentVariable('OPENAPI_PASCAL_TEST_CP') = '1252' then
    DefaultSystemCodePage := 1252;
{$ENDIF}
  RunJsonTests;
  RunHashTests;
  RunTypesTests;
  RunHttpTests;
  RunClientTests;
  PrintSummary;
  // not Halt: with a code page switched at run time, FPC's Halt path leaves one heap block
  // behind (an RTL artifact heaptrc would report)
  ExitCode := ExitCodeForRun;
end.
