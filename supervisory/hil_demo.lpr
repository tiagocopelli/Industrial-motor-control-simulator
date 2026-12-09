program hil_demo;
{$mode objfpc}{$codepage utf8}{$H+}
uses Windows, SysUtils, protocol, hil_controller, data_logger;
type
  TProgressoConsole = class
    LastPrint: Double;
    procedure ImprimirAmostra(const S: TAmostraHIL);
  end;
var ControladorAtivo: TControladorHIL;
function SinalConsole(Codigo: DWORD): BOOL; stdcall;
begin
  Result := Codigo in [CTRL_C_EVENT, CTRL_BREAK_EVENT, CTRL_CLOSE_EVENT];
  if Result and (ControladorAtivo <> nil) then ControladorAtivo.SolicitarParada;
end;
procedure TProgressoConsole.ImprimirAmostra(const S: TAmostraHIL);
begin
  if S.TempoReal - LastPrint >= 1 then begin
    WriteLn(Format('t=%.3fs ref=%.0f rpm=%.3f erro=%.3f duty=%.3f%% corrente=%.4fA torque=%.5fNm período=%.3fms',
      [S.TempoReal, S.Referencia, S.Velocidade, S.Erro, S.CicloAtivo, S.Corrente, S.Torque, S.PeriodoCicloMs], FormatoDecimal));
    LastPrint := S.TempoReal;
  end;
end;
procedure ImprimirResumo(const S: TResumoHIL; Controller: TControladorHIL);
begin
  WriteLn('Resumo HIL medido (a temporização do Windows não é determinística):');
  WriteLn('amostras=', S.Amostras, ' prazos_perdidos=', S.PrazosPerdidos, ' parada_confirmada=', Controller.ParadaConfirmada);
  if S.Amostras > 0 then begin
    WriteLn(Format('decorrido=%.6fs RMSE=%.6f RPM period_mean/mínimo/máximo=%.6f/%.6f/%.6f ms RMS_jitter=%.6f ms max_abs_jitter=%.6f ms',
      [S.Duracao, S.RMSE, S.PeriodoMedioMs, S.PeriodoMinimoMs, S.PeriodoMaximoMs, S.RMSVariacaoMs, S.MaxAbsVariacaoMs], FormatoDecimal));
    WriteLn('rise_10_90_s=', TextoMetrica(S.TempoSubida), ' settling_2pct_s=', TextoMetrica(S.TempoAcomodacao),
      ' sobressinal_pct=', TextoMetrica(S.SobressinalPct), ' steady_mean_error_rpm=', TextoMetrica(S.ErroRegime));
  end else WriteLn('Métricas de resposta e tempo: N/D (nenhuma amostra HIL concluída).');
  if Controller.ErroEncerramento <> '' then WriteLn('Encerramento: ', Controller.ErroEncerramento);
  WriteLn('Os ganhos são provisórios. Aprovar a comunicação não comprova a estabilidade da malha fechada.');
end;
procedure Executar;
var Configuracao: TConfiguracaoHIL; I, ValorInteiro: Integer; Nome, Valor: string;
    Progresso: TProgressoConsole;
  function Numero(const Texto: string): Double;
  begin
    if not TryStrToFloat(Texto, Result, FormatoDecimal) then raise Exception.Create('Número inválido: ' + Texto);
    if not Finito(Result) then raise Exception.Create('Os argumentos numéricos devem ser finitos.');
  end;
  function Inteiro(const Texto: string): Integer;
  begin if not TryStrToInt(Texto, Result) then raise Exception.Create('Era esperado um número inteiro: ' + Texto); end;
begin
  Configuracao := TControladorHIL.Padroes;
  I := 1;
  while I <= ParamCount do begin
    Nome := ParamStr(I);
    if Nome = '--ajuda' then begin
      WriteLn('Uso: hil_demo.exe [--porta COM11] [--referencia 1500] [--duracao 15] [--periodo-ms 20]');
      WriteLn('  [--kp 0.08] [--ki 0.12] [--kd 0.005] [--carga 0] [--saida hil.csv] [--dll motor_simulator.dll]');
      WriteLn('  [--instante-referencia segundos --degrau-rpm RPM] [--instante-carga segundos --degrau-carga Nm]');
      WriteLn('  [--prazo-ms 150] [--espera-inicial-ms 2000]');
      Exit;
    end;
    if I = ParamCount then raise Exception.Create('Valor da opção ausente.');
    Valor := ParamStr(I + 1);
    if Nome = '--porta' then Configuracao.NomePorta := Valor
    else if Nome = '--referencia' then Configuracao.ReferenciaRPM := Inteiro(Valor)
    else if Nome = '--duracao' then Configuracao.DuracaoS := Numero(Valor)
    else if Nome = '--periodo-ms' then Configuracao.PeriodoMs := Numero(Valor)
    else if Nome = '--kp' then Configuracao.Kp := Numero(Valor)
    else if Nome = '--ki' then Configuracao.Ki := Numero(Valor)
    else if Nome = '--kd' then Configuracao.Kd := Numero(Valor)
    else if Nome = '--carga' then Configuracao.TorqueCarga := Numero(Valor)
    else if Nome = '--saida' then Configuracao.ArquivoSaida := Valor
    else if Nome = '--dll' then Configuracao.NomeBiblioteca := Valor
    else if Nome = '--instante-referencia' then Configuracao.InstanteDegrauReferencia := Numero(Valor)
    else if Nome = '--degrau-rpm' then Configuracao.RPMDegrauReferencia := Inteiro(Valor)
    else if Nome = '--instante-carga' then Configuracao.InstanteDegrauCarga := Numero(Valor)
    else if Nome = '--degrau-carga' then Configuracao.ValorDegrauCarga := Numero(Valor)
    else if (Nome = '--prazo-ms') or (Nome = '--espera-inicial-ms') then begin
      ValorInteiro := Inteiro(Valor);
      if ValorInteiro < 0 then raise Exception.Create('O prazo e a espera não podem ser negativos.');
      if Nome = '--prazo-ms' then Configuracao.PrazoComandoMs := ValorInteiro else Configuracao.EsperaInicialMs := ValorInteiro;
    end else raise Exception.Create('Opção desconhecida: ' + Nome);
    Inc(I, 2);
  end;
  TControladorHIL.ValidarConfiguracao(Configuracao);
  ControladorAtivo := TControladorHIL.Create;
  Progresso := TProgressoConsole.Create;
  SetConsoleCtrlHandler(@SinalConsole, True);
  try
    ControladorAtivo.AoAmostrar := @Progresso.ImprimirAmostra;
    try ControladorAtivo.Executar(Configuracao);
    finally ImprimirResumo(ControladorAtivo.Resumo, ControladorAtivo); end;
  finally
    SetConsoleCtrlHandler(@SinalConsole, False);
    FreeAndNil(ControladorAtivo); Progresso.Free;
  end;
end;
begin
  try Executar;
  except on E: Exception do begin WriteLn(StdErr, 'FALHA HIL: ', E.Message); ExitCode := 1; end; end;
end.
