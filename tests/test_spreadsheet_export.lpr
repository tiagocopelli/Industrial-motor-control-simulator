program test_spreadsheet_export;
{$mode objfpc}{$codepage utf8}{$H+}
uses SysUtils, Windows, ShellApi, spreadsheet_export;
var Argumentos: PPWideChar; Quantidade: Integer;
begin
  SetMultiByteConversionCodePage(CP_UTF8);
  try
    if ParamCount<>2 then raise Exception.Create('Uso: test_spreadsheet_export origem.csv destino.xlsx');
    Argumentos := CommandLineToArgvW(GetCommandLineW, @Quantidade);
    if Argumentos=nil then raise Exception.Create('Não foi possível ler os argumentos.');
    try
      ExportarPlanilha(UTF8Encode(UnicodeString(Argumentos[1])),UTF8Encode(UnicodeString(Argumentos[2])));
    finally LocalFree(HLOCAL(Argumentos)); end;
    WriteLn('Planilha exportada: ',ParamStr(2));
  except on E: Exception do begin WriteLn(StdErr,E.Message); Halt(1); end; end;
end.
