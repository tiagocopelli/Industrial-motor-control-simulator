program test_hil_controller;
{$mode objfpc}{$codepage utf8}{$H+}
uses SysUtils, Classes, Math, protocol, serial_comm, motor_api, data_logger, hil_controller;
type
  TRelogioSimulado = class(TRelogioHIL)
    ValorAtual, ExtraWait: Double;
    function Segundos: Double; override;
    procedure WaitUntil(Alvo: Double); override;
  end;
  TSessaoSimulada = class(TSessaoProtocolo)
    Clock: TRelogioSimulado;
    Opened, Executando: Boolean;
    Referencia, Medicao, Inicios, Paradas, Medicoes: Integer;
    UltimaMedicao, Latencia: Double;
    Modo: string;
    Commands: TStringList;
    constructor Create(AClock: TRelogioSimulado);
    destructor Destroy; override;
    procedure Conectar(const NomePorta: string); override;
    procedure Desconectar; override;
    procedure Sincronizar; override;
    function Conectada: Boolean; override;
    function Solicitar(const Comando: RawByteString; PrazoMs: Cardinal): RawByteString; override;
  end;
  TParadaNaAmostra = class
    Controller: TControladorHIL;
    procedure Receive(const S: TAmostraHIL);
  end;
var Verificacoes: Integer = 0;
procedure Exigir(Condicao: Boolean; const TextoMensagem: string);
begin Inc(Verificacoes); if not Condicao then raise Exception.Create('FALHOU: ' + TextoMensagem); end;
procedure CloseTo(Actual, Expected, Tolerance: Double; const TextoMensagem: string);
begin Exigir(Finito(Actual) and (Abs(Actual - Expected) <= Tolerance), TextoMensagem); end;
procedure TParadaNaAmostra.Receive(const S: TAmostraHIL);
begin
  Exigir(S.TempoReal > 0, 'stop retorno recebe um obtido amostra');
  Controller.SolicitarParada;
end;
function TRelogioSimulado.Segundos: Double;
begin Result := ValorAtual; end;
procedure TRelogioSimulado.WaitUntil(Alvo: Double);
begin
  ValorAtual := Max(ValorAtual, Alvo);
  if (ValorAtual > 0.01) and (ExtraWait > 0) then begin ValorAtual := ValorAtual + ExtraWait; ExtraWait := 0; end;
end;
constructor TSessaoSimulada.Create(AClock: TRelogioSimulado);
begin inherited Create; Clock := AClock; Commands := TStringList.Create; Latencia := 0.001; end;
destructor TSessaoSimulada.Destroy;
begin Commands.Free; inherited Destroy; end;
procedure TSessaoSimulada.Conectar(const NomePorta: string);
begin Exigir(NomePorta = 'COM11', 'configured port'); Opened := True; Commands.Add('CONNECT'); end;
procedure TSessaoSimulada.Desconectar;
begin Opened := False; Commands.Add('DISCONNECT'); end;
procedure TSessaoSimulada.Sincronizar;
begin Commands.Add('SYNC'); end;
function TSessaoSimulada.Conectada: Boolean;
begin Result := Opened; end;
function TSessaoSimulada.Solicitar(const Comando: RawByteString; PrazoMs: Cardinal): RawByteString;
var CicloAtivo: Double;
begin
  if not Opened then raise EErroSerial.Create('simulado desconectado.');
  Commands.Add(string(Comando));
  if (Modo = 'expiracao') and (Comando = 'TELEMETRIA') then begin
    Clock.ValorAtual := Clock.ValorAtual + PrazoMs / 1000.0; Opened := False;
    raise EPrazoSerialExpirado.Create('Injected serial expiracao.');
  end;
  if (Modo = 'disconnect') and (Comando = 'TELEMETRIA') then begin
    Opened := False; raise EErroESerial.CriarErroES('Injected disconnect', 'COM11', 1167);
  end;
  if Latencia > PrazoMs / 1000.0 then raise EPrazoSerialExpirado.Create('simulado comando excede prazo.');
  Clock.ValorAtual := Clock.ValorAtual + Latencia;
  if Clock.ValorAtual - UltimaMedicao >= 0.5 then Executando := False;
  if Comando = 'TESTAR' then Exit('PRONTO');
  if Comando = 'VERSAO' then begin if Modo = 'version' then Exit('VERSAO:0.1') else Exit('VERSAO:0.5.0'); end;
  if Comando = 'CRC16:123456789' then begin if Modo = 'crc' then Exit('CRC16:0000') else Exit('CRC16:4B37'); end;
  if Comando = 'PARAR' then begin Executando := False; Inc(Paradas); Exit('OK:PARAR'); end;
  if Comando = 'ESTADO' then begin
    if Executando then Result := 'ESTADO:EM_EXECUCAO,' else Result := 'ESTADO:PARADO,';
    Exit(Result + IntToStr(Referencia));
  end;
  if Comando = 'LER_SAIDA' then Exit('SAIDA:0.000');
  if Copy(Comando,1,Length('DEFINIR_RPM:')) = 'DEFINIR_RPM:' then begin
    Referencia := StrToInt(string(Copy(Comando,Length('DEFINIR_RPM:')+1, MaxInt))); Exit('OK:' + IntToStr(Referencia));
  end;
  if Copy(Comando,1,Length('DEFINIR_PID:')) = 'DEFINIR_PID:' then Exit('OK:DEFINIR_PID');
  if Copy(Comando,1,Length('MEDICAO:')) = 'MEDICAO:' then begin
    Medicao := StrToInt(string(Copy(Comando,Length('MEDICAO:')+1, MaxInt))); UltimaMedicao := Clock.ValorAtual; Inc(Medicoes);
    Exit('OK:MEDICAO:' + IntToStr(Medicao));
  end;
  if Comando = 'INICIAR' then begin
    Inc(Inicios);
    if Clock.ValorAtual - UltimaMedicao >= 0.5 then Exit('ERRO:MEDICAO_EXPIRADA');
    Executando := True; Exit('OK:INICIAR');
  end;
  if Comando = 'TELEMETRIA' then begin
    if Modo = 'nan' then Exit('TELEMETRIA:EM_EXECUCAO,1500,0,nan');
    if Modo = 'infinity' then Exit('TELEMETRIA:EM_EXECUCAO,1500,0,inf');
    if Modo = 'duty' then Exit('TELEMETRIA:EM_EXECUCAO,1500,0,101.000');
    if Modo = 'malformed' then Exit('UNEXPECTED');
    if Modo = 'parado' then Exit('TELEMETRIA:PARADO,1500,0,0.000');
    if Modo = 'feedback' then Exit('TELEMETRIA:EM_EXECUCAO,1500,3000,40.000');
    if Modo = 'referencia' then Exit('TELEMETRIA:EM_EXECUCAO,500,0,40.000');
    CicloAtivo := Min(100, Max(0, 0.08 * (Referencia - Medicao))); { Atuador proporcional simulado; não representa o PID do firmware. }
    if Executando then Result := 'TELEMETRIA:EM_EXECUCAO,' else begin Result := 'TELEMETRIA:PARADO,'; CicloAtivo := 0; end;
    Exit(Result + IntToStr(Referencia) + ',' + IntToStr(Medicao) + ',' +
      FloatToStrF(CicloAtivo, ffFixed, 12, 3, FormatoDecimal));
  end;
  raise Exception.Create('Unhandled simulado comando: ' + string(Comando));
end;
procedure TestarExecucao(const Modo: string; Slow, Eventos: Boolean);
var Clock: TRelogioSimulado; Sessao: TSessaoSimulada; Controller: TControladorHIL; Configuracao: TConfiguracaoHIL;
    LancouErro: Boolean; Before: Integer; Resumo: TResumoHIL; Lines, Fields: TStringList; Numeric: Double;
begin
  Clock := TRelogioSimulado.Create; Sessao := TSessaoSimulada.Create(Clock);
  Controller := TControladorHIL.Create(Sessao, nil, Clock);
  try
    Configuracao := TControladorHIL.Padroes; Configuracao.DuracaoS := 0.25; Configuracao.EsperaInicialMs := 0;
    Configuracao.ArquivoSaida := 'test-hil-' + Modo + '.csv'; Sessao.Modo := Modo;
    if Slow then Sessao.Latencia := 0.09;
    if Modo = 'stall' then Clock.ExtraWait := 0.45;
    if Modo = 'range' then begin Sessao.Latencia := 0.09; Configuracao.TorqueCarga := 0.5; end;
    if Eventos then begin Configuracao.InstanteDegrauReferencia := 0.08; Configuracao.RPMDegrauReferencia := 1000;
      Configuracao.InstanteDegrauCarga := 0.12; Configuracao.ValorDegrauCarga := 0.02; end;
    LancouErro := False;
    try Controller.Executar(Configuracao); except on E: Exception do begin
      LancouErro := True;
      if Modo = 'ok' then raise Exception.Create('inesperado HIL fixture falha: ' + E.Message);
    end; end;
    Exigir(LancouErro = (Modo <> 'ok'), 'esperado run outcome para ' + Modo);
    Exigir(not Sessao.Conectada, 'sessão closed');
    CloseTo(Controller.CicloAtivoVirtual, 0, 0, 'virtual duty zero depois encerramento');
    Exigir(Sessao.Paradas >= 1, 'PARAR sent when um conexão exists');
    if Modo = 'ok' then begin
      Exigir(Controller.ParadaConfirmada and not Controller.FalhaBloqueada, 'normal PARAR/saída/estado confirmado');
      Exigir(Sessao.Inicios = 1, 'exatamente one explícito INICIAR');
      Exigir(Sessao.Commands[0] = 'CONNECT', 'inicial connect');
      Exigir(Sessao.Commands[1] = 'SYNC', 'inicialização input synchronization');
      Exigir(Sessao.Commands[2] = 'TESTAR', 'TESTAR sequence');
      Exigir(Sessao.Commands[3] = 'VERSAO', 'VERSAO sequence');
      Exigir(Sessao.Commands[4] = 'CRC16:123456789', 'assembly CRC diagnóstico sequence');
      Exigir(Sessao.Commands[5] = 'PARAR', 'PARAR antes configuração');
      Exigir(Sessao.Commands[6] = 'ESTADO', 'parado confirmation');
      Exigir(Sessao.Commands[7] = 'DEFINIR_RPM:1500', 'referência configured');
      Exigir(Sessao.Commands[8] = 'DEFINIR_PID:0.08,0.12,0.005', 'gains configured');
      Exigir(Sessao.Commands[9] = 'MEDICAO:0', 'inicial válido medição');
      Exigir(Sessao.Commands[10] = 'INICIAR', 'explícito INICIAR sequence');
      Exigir(Sessao.Commands[11] = 'MEDICAO:0', 'medição renovado during INICIAR confirmation');
      Exigir(Sessao.Commands[12] = 'ESTADO', 'executando confirmation');
      Exigir(Sessao.Medicoes > 1, 'repetido medição');
      Resumo := Controller.Resumo;
      Exigir(Resumo.Amostras > 0, 'amostras collected');
      Exigir(Resumo.RMSE > 0, 'medido erro in plant fixture');
      if Slow then Exigir(Resumo.PrazosPerdidos > 0, 'slow communication records prazo misses')
      else CloseTo(Resumo.PeriodoMedioMs, 0.25 / Resumo.Amostras * 1000, 1e-6, 'medido cycle periods');
      if Eventos then begin
        Exigir(Sessao.Commands.IndexOf('DEFINIR_RPM:1000') >= 0, 'referencia alteração evento');
        Exigir(not Resumo.TempoSubida.Available, 'varying-referencia rise metric N/D');
      end;
    end else begin
      Exigir(Controller.FalhaBloqueada, 'falha latched');
      Before := Sessao.Commands.Count;
      LancouErro := False;
      try Controller.Executar(Configuracao); except on E: EErroHIL do LancouErro := True; end;
      Exigir(LancouErro and (Sessao.Commands.Count = Before), 'nenhum automatic reinício ou reconnect depois falha');
      if (Modo = 'expiracao') or (Modo = 'disconnect') then Exigir(not Controller.ParadaConfirmada, 'não-pode afirmar PARAR depois disconnection')
      else Exigir(Controller.ParadaConfirmada, 'PARAR still confirmado depois um parse/safety falha');
    end;
    Lines := TStringList.Create;
    try
      Lines.LoadFromFile(TBibliotecaMotor.CaminhoAplicacao(Configuracao.ArquivoSaida));
      Exigir(Pos('tempo_s,referencia_rpm,velocidade_rpm,erro_rpm,ciclo_ativo_pct', Lines[0]) = 1, 'CSV required header');
      Exigir(Pos('tempo_real_s,tempo_trabalho_ms,atraso_prazo_ms', Lines[0]) > 0, 'CSV obtido temporização');
      Exigir(Lines.Count >= 2, 'CSV terminal record');
      Fields := TStringList.Create;
      try
        Fields.StrictDelimiter := True; Fields.Delimiter := ','; Fields.QuoteChar := #0;
        Fields.DelimitedText := Lines[1];
        Exigir(Fields.Count = 17, 'CSV decimal points preserve 17 columns under decimal-comma locale');
        Exigir(TryStrToFloat(Fields[2], Numeric, FormatoDecimal), 'CSV velocidade é numeric');
        Exigir(Finito(Numeric), 'CSV velocidade finito');
      finally Fields.Free; end;
      if Modo = 'ok' then Exigir(Pos(',parado', Lines[Lines.Count - 1]) > 0, 'normal terminal CSV row')
      else Exigir(Pos(',falha', Lines[Lines.Count - 1]) > 0, 'falha terminal CSV row');
    finally Lines.Free; end;
  finally Controller.Free; Sessao.Free; Clock.Free; end;
end;
procedure TestarFalhaArquivo;
var Clock: TRelogioSimulado; Sessao: TSessaoSimulada; Motor: TBibliotecaMotor;
    Controller: TControladorHIL; Configuracao: TConfiguracaoHIL; LancouErro: Boolean;
begin
  Clock := TRelogioSimulado.Create; Sessao := TSessaoSimulada.Create(Clock); Motor := TBibliotecaMotor.Create;
  Controller := TControladorHIL.Create(Sessao, Motor, Clock);
  try
    Configuracao := TControladorHIL.Padroes;
    Configuracao.ArquivoSaida := 'hil-missing-directory-for-test/trace.csv';
    LancouErro := False;
    try Controller.Executar(Configuracao); except on E: Exception do LancouErro := True; end;
    Exigir(LancouErro and Controller.FalhaBloqueada, 'CSV-open falha latched');
    Exigir((Sessao.Commands.IndexOf('CONNECT') < 0) and (Sessao.Commands.IndexOf('INICIAR') < 0),
      'CSV-open falha occurs antes serial opening ou INICIAR');
    Exigir(not Motor.Carregada and not Sessao.Conectada, 'resources released depois logger falha');
    CloseTo(Controller.CicloAtivoVirtual, 0, 0, 'logger falha leaves virtual saída zero');
  finally Controller.Free; Motor.Free; Sessao.Free; Clock.Free; end;
end;
procedure TestarParadaSolicitada;
var Clock: TRelogioSimulado; Sessao: TSessaoSimulada; Controller: TControladorHIL;
    Configuracao: TConfiguracaoHIL; Stopper: TParadaNaAmostra;
begin
  Clock := TRelogioSimulado.Create; Sessao := TSessaoSimulada.Create(Clock);
  Controller := TControladorHIL.Create(Sessao, nil, Clock); Stopper := TParadaNaAmostra.Create;
  try
    Configuracao := TControladorHIL.Padroes; Configuracao.DuracaoS := 1; Configuracao.EsperaInicialMs := 0;
    Configuracao.ArquivoSaida := 'test-hil-requested-stop.csv';
    Stopper.Controller := Controller; Controller.AoAmostrar := @Stopper.Receive;
    Controller.Executar(Configuracao);
    Exigir(Controller.Resumo.Amostras = 1, 'explícito stop exits antes another controle cycle');
    Exigir(Controller.ParadaConfirmada and not Controller.FalhaBloqueada, 'solicitado stop confirms safe normal encerramento');
    Exigir(not Sessao.Conectada, 'solicitado stop releases serial conexão');
    CloseTo(Controller.CicloAtivoVirtual, 0, 0, 'solicitado stop leaves zero virtual saída');
  finally Stopper.Free; Controller.Free; Sessao.Free; Clock.Free; end;
end;
procedure TestarMetricas;
const Speeds: array[0..9] of Double = (100,500,900,1100,1000,1000,1000,1000,1000,1000);
var Metrics: TMetricasExecucao; S: TAmostraHIL; Result: TResumoHIL; I: Integer;
begin
  Metrics := TMetricasExecucao.Create;
  try
    Result := Metrics.Resumo;
    Exigir((Result.Amostras = 0) and not Result.TempoSubida.Available, 'vazia métricas N/D');
    for I := 0 to 9 do begin
      S := Default(TAmostraHIL); S.TempoReal := I + 1; S.TempoSimulado := S.TempoReal;
      S.Referencia := 1000; S.Velocidade := Speeds[I]; S.Erro := 1000 - S.Velocidade;
      S.PeriodoCicloMs := 20; S.PrazoPerdido := Ord(I = 3); Metrics.Add(S);
    end;
    Result := Metrics.Resumo;
    Exigir(Result.TempoSubida.Available, 'rise disponível'); CloseTo(Result.TempoSubida.Valor, 2, 1e-12, 'rise 10-90');
    Exigir(Result.TempoAcomodacao.Available, 'settling disponível'); CloseTo(Result.TempoAcomodacao.Valor, 5, 1e-12, 'settling depois last excursion');
    CloseTo(Result.SobressinalPct.Valor, 10, 1e-12, 'overshoot');
    Exigir(Result.ErroRegime.Available, 'regime média disponível'); CloseTo(Result.ErroRegime.Valor, 0, 0, 'regime erro');
    CloseTo(Result.RMSE, Sqrt(108000), 1e-9, 'RMSE'); CloseTo(Result.PeriodoMedioMs, 20, 0, 'média período');
    Exigir(Result.PrazosPerdidos = 1, 'prazo quantidade'); CloseTo(Result.RMSVariacaoMs, 0, 0, 'RMS jitter');
    S.TempoReal := 11; S.Referencia := 500; S.Velocidade := 500; S.Erro := 0; Metrics.Add(S);
    Result := Metrics.Resumo;
    Exigir(not Result.TempoSubida.Available and not Result.TempoAcomodacao.Available and not Result.SobressinalPct.Available,
      'single-step métricas indisponível para referencia changes');
  finally Metrics.Free; end;
  Metrics := TMetricasExecucao.Create;
  try
    S := Default(TAmostraHIL); S.TempoReal := 0.2; S.Referencia := 1000; S.Velocidade := 1000; S.PeriodoCicloMs := 200;
    Metrics.Add(S); Result := Metrics.Resumo;
    Exigir(not Result.TempoSubida.Available, 'coarse single-amostra 10/90 crossing é N/D, não zero');
    Exigir(not Result.TempoAcomodacao.Available, 'curto observation não-pode establish settling');
  finally Metrics.Free; end;
end;
procedure TestarValidacao;
var Bad: array[0..3] of Double; I: Integer; LancouErro: Boolean; Configuracao: TConfiguracaoHIL;
begin
  Bad[0] := NaN; Bad[1] := Infinity; Bad[2] := -0.1; Bad[3] := 3000.1;
  for I := 0 to High(Bad) do begin
    LancouErro := False;
    try TControladorHIL.MedicaoInteira(Bad[I]); except on E: EErroHIL do LancouErro := True; end;
    Exigir(LancouErro, 'não-finito ou out-of-envelope medição rejeitado sem clipping');
  end;
  Exigir(TControladorHIL.MedicaoInteira(1.5) = 2, 'nearest half-up medição');
  Exigir(TControladorHIL.MedicaoInteira(3000) = 3000, 'medição endpoint');
  Configuracao := TControladorHIL.Padroes; Configuracao.PeriodoMs := 500;
  LancouErro := False;
  try TControladorHIL.ValidarConfiguracao(Configuracao); except on E: EErroHIL do LancouErro := True; end;
  Exigir(LancouErro, 'unsafe communication período rejeitado');
end;
procedure TestarExpiracaoFisica(const Porta: string);
var Sessao: TSessaoProtocolo;
begin
  Sessao := TSessaoProtocolo.Create;
  try
    Sessao.Conectar(Porta); Sleep(2000); Sessao.Sincronizar;
    TSessaoProtocolo.ConferirResposta(Sessao.Solicitar('TESTAR',150), 'PRONTO');
    TSessaoProtocolo.ConferirResposta(Sessao.Solicitar('PARAR',150), 'OK:PARAR');
    TSessaoProtocolo.ConferirResposta(Sessao.Solicitar('DEFINIR_RPM:500',150), 'OK:500');
    TSessaoProtocolo.ConferirResposta(Sessao.Solicitar('MEDICAO:0',150), 'OK:MEDICAO:0');
    TSessaoProtocolo.ConferirResposta(Sessao.Solicitar('INICIAR',150), 'OK:INICIAR');
    Sleep(650);
    TSessaoProtocolo.ConferirResposta(Sessao.Solicitar('ESTADO',150), 'ESTADO:PARADO,500');
    TSessaoProtocolo.ConferirResposta(Sessao.Solicitar('LER_SAIDA',150), 'SAIDA:0.000');
    TSessaoProtocolo.ConferirResposta(Sessao.Solicitar('INICIAR',150), 'ERRO:MEDICAO_EXPIRADA');
    WriteLn('Verificações físicas de expiração da medição aprovadas (não representam um teste de estabilidade).');
  finally
    if Sessao.Conectada then begin try Sessao.Solicitar('PARAR',150); except end; end;
    Sessao.Free;
  end;
end;
var Modos: array[0..12] of string = ('ok','expiracao','disconnect','nan','infinity','duty','malformed',
                                   'parado','feedback','referencia','version','crc','range');
    I: Integer; SeparadorOriginal: Char;
begin
  try
    if ParamCount = 2 then begin
      if ParamStr(1) <> '--expiracao-fisica' then raise Exception.Create('Use --expiracao-fisica COM11.');
      TestarExpiracaoFisica(ParamStr(2));
    end else begin
      if ParamCount <> 0 then raise Exception.Create('Uso: test_hil_controller.exe [--expiracao-fisica COM11]');
      SeparadorOriginal := DefaultFormatSettings.DecimalSeparator;
      DefaultFormatSettings.DecimalSeparator := ',';
      try
        for I := 0 to High(Modos) do TestarExecucao(Modos[I], False, False);
        TestarExecucao('ok', True, False); TestarExecucao('ok', False, True); TestarExecucao('ok', True, True); TestarExecucao('stall', False, False);
        TestarMetricas; TestarValidacao; TestarFalhaArquivo; TestarParadaSolicitada;
      finally DefaultFormatSettings.DecimalSeparator := SeparadorOriginal; end;
      WriteLn('Todas as ', Verificacoes, ' verificações HIL determinísticas aprovadas (protocolo simulado e DLL Fortran real).');
    end;
  except on E: Exception do begin WriteLn(StdErr, E.ClassName, ': ', E.Message); ExitCode := 1; end; end;
end.
