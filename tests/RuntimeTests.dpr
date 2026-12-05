{$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
program RuntimeTests;

{$APPTYPE CONSOLE}

uses
  SysUtils,
  TestHarness,
  TestJson,
  TestHash,
  TestTypes,
  TestHttp,
  TestClient;

begin
  RunJsonTests;
  RunHashTests;
  RunTypesTests;
  RunHttpTests;
  RunClientTests;
  PrintSummary;
  Halt(ExitCodeForRun);
end.
