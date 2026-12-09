program benchmark_hil_clock;
{$mode objfpc}{$codepage utf8}{$H+}
uses SysUtils, hil_controller;
var Clock: TRelogioHIL; Saida: TextFile; Nome, NomeModo: string;
    Modo, I: Integer; Inicio, Elapsed: Double; Configuracoes: TFormatSettings;
begin
  try
    Configuracoes := DefaultFormatSettings; Configuracoes.DecimalSeparator := '.';
    if ParamCount <> 1 then raise Exception.Create('Uso: benchmark_hil_clock.exe output.csv');
    Nome := ExpandFileName(ParamStr(1));
    if FileExists(Nome) then raise Exception.Create('Não é permitido substituir resultados existentes.');
    AssignFile(Saida, Nome); Rewrite(Saida);
    try
      WriteLn(Saida, 'modo_solicitado,alta_resolucao_ativa,iteracao,solicitado_ms,decorrido_ms,atraso_ms');
      for Modo := 0 to 1 do begin
        Clock := TRelogioHIL.Create(Modo = 1);
        try
          if Modo = 0 then NomeModo := 'legado' else NomeModo := 'alta_resolucao';
          WriteLn(NomeModo, ': alta_resolucao_ativa=', Clock.AltaResolucao);
          for I := 1 to 100 do begin
            Inicio := Clock.Segundos;
            Clock.WaitUntil(Inicio + 0.020);
            Elapsed := (Clock.Segundos - Inicio) * 1000;
            WriteLn(Saida, Format('%s,%d,%d,20,%.9f,%.9f',
              [NomeModo, Ord(Clock.AltaResolucao), I, Elapsed, Elapsed - 20], Configuracoes));
          end;
        finally Clock.Free; end;
      end;
    finally CloseFile(Saida); end;
  except on E: Exception do begin WriteLn(StdErr, E.Message); ExitCode := 1; end; end;
end.
