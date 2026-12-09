unit hil_controller;
{$mode objfpc}{$codepage utf8}{$H+}
interface
uses Windows, SysUtils, Math, protocol, motor_api, data_logger;
const HIL_LIMITE_MEDICAO_S = 0.400;
type
  EErroHIL = class(Exception);
  TConfiguracaoHIL = record
    NomePorta, NomeBiblioteca, ArquivoSaida: string;
    ReferenciaRPM: Integer;
    DuracaoS, PeriodoMs, Kp, Ki, Kd, TorqueCarga: Double;
    PrazoComandoMs, EsperaInicialMs: Cardinal;
    InstanteDegrauReferencia, InstanteDegrauCarga, ValorDegrauCarga: Double;
    RPMDegrauReferencia: Integer;
    ManterRecursos: Boolean; { O trabalhador da GUI mantém uma conexão ociosa saudável sob propriedade do chamador. }
  end;
  TRelogioHIL = class
  private
    FFrequencia: Int64;
    FTemporizador: THandle;
    FAltaResolucao: Boolean;
  public
    constructor Create(PreferirAltaResolucao: Boolean = True);
    destructor Destroy; override;
    function Segundos: Double; virtual;
    procedure WaitUntil(Alvo: Double); virtual;
    property AltaResolucao: Boolean read FAltaResolucao;
  end;
  TEventoAmostra = procedure(const S: TAmostraHIL) of object;
  TAtualizacaoHIL = record
    ReferenciaPendente, CargaPendente: Boolean;
    ReferenciaRPM: Integer;
    TorqueCarga: Double;
  end;
  TEventoAtualizacao = procedure(out Update: TAtualizacaoHIL) of object;
  TEventoCancelamento = function: Boolean of object;
  TControladorHIL = class
  private
    FProtocolo: TSessaoProtocolo;
    FMotor: TBibliotecaMotor;
    FRelogio: TRelogioHIL;
    FDonoProtocolo, FDonoMotor, FDonoRelogio: Boolean;
    FLogger: TRegistradorDados;
    FMetricas: TMetricasExecucao;
    FConfiguracao: TConfiguracaoHIL;
    FExecutando, FFaultLatched, FLimpo, FStopConfirmed, FSessaoIniciada: Boolean;
    FInicio, FUltimaPlanta, FSimTime, FUltimoEnvioMedicao, FCicloAtivo, FCarga: Double;
    FReferencia: Integer;
    FUltimaAmostra: TAmostraHIL;
    FErro, FErroEncerramento: string;
    FParadaSolicitada: LongInt;
    FAoAmostrar: TEventoAmostra;
    FAoAtualizar: TEventoAtualizacao;
    FAoVerificarCancelamento: TEventoCancelamento;
    procedure VerificarMotor(Codigo: LongInt; const Operacao: string);
    function SolicitarResposta(const Comando: RawByteString): RawByteString;
    procedure ConferirResposta(const Comando, Resposta: RawByteString);
    function EnviarMedicao(RPM: Integer): Double;
    procedure LerMotor(out RPM, Corrente, Torque: Double);
    procedure AvancarPlanta(Alvo: Double);
    procedure Encerrar(Falhou: Boolean);
    procedure AplicarAtualizacaoExterna;
    function Cancelado: Boolean;
  public
    constructor Create(AProtocol: TSessaoProtocolo = nil; AMotor: TBibliotecaMotor = nil; AClock: TRelogioHIL = nil);
    destructor Destroy; override;
    class function Padroes: TConfiguracaoHIL; static;
    class procedure ValidarConfiguracao(const Configuracao: TConfiguracaoHIL); static;
    class function MedicaoInteira(RPM: Double): Integer; static;
    procedure Executar(const Configuracao: TConfiguracaoHIL);
    procedure SolicitarParada;
    function Resumo: TResumoHIL;
    property AoAmostrar: TEventoAmostra read FAoAmostrar write FAoAmostrar;
    property AoAtualizar: TEventoAtualizacao read FAoAtualizar write FAoAtualizar;
    property AoVerificarCancelamento: TEventoCancelamento read FAoVerificarCancelamento write FAoVerificarCancelamento;
    property FalhaBloqueada: Boolean read FFaultLatched;
    property CicloAtivoVirtual: Double read FCicloAtivo;
    property ParadaConfirmada: Boolean read FStopConfirmed;
    property MensagemErro: string read FErro;
    property ErroEncerramento: string read FErroEncerramento;
  end;
implementation
type
  TCreateTimerEx = function(Attributes: PSecurityAttributes; Nome: PWideChar;
    Flags, DesiredAccess: DWORD): THandle; stdcall;
constructor TRelogioHIL.Create(PreferirAltaResolucao: Boolean);
var CreateTimerEx: TCreateTimerEx;
begin
  inherited Create;
  if not QueryPerformanceFrequency(FFrequencia) or (FFrequencia <= 0) then raise EErroHIL.Create('Contador de alta resolução indisponível.');
  { A alta resolução pertence a este temporizador; não altera a resolução global
    nem configurações de drivers. Em Windows antigos, mantém uma alternativa
    bloqueante segura. PreferirAltaResolucao=False permite comparar os tempos. }
  if PreferirAltaResolucao then begin
    Pointer(CreateTimerEx) := GetProcAddress(GetModuleHandleW('kernel32.dll'), 'CreateWaitableTimerExW');
    if Assigned(CreateTimerEx) then begin
      { MANUAL_RESET | HIGH_RESOLUTION; acesso SYNCHRONIZE | TIMER_MODIFY_STATE. }
      FTemporizador := CreateTimerEx(nil, nil, $00000003, $00100002);
      FAltaResolucao := FTemporizador <> 0;
    end;
  end;
  if FTemporizador = 0 then FTemporizador := CreateWaitableTimerW(nil, True, nil);
  if FTemporizador = 0 then raise EErroHIL.Create('Não foi possível criar o temporizador HIL.');
end;
destructor TRelogioHIL.Destroy;
begin if FTemporizador <> 0 then CloseHandle(FTemporizador); inherited Destroy; end;
function TRelogioHIL.Segundos: Double;
var Contador: Int64;
begin
  Contador := 0;
  if not QueryPerformanceCounter(Contador) then raise EErroHIL.Create('Falha ao ler o contador de alta resolução.');
  Result := Contador / FFrequencia;
end;
procedure TRelogioHIL.WaitUntil(Alvo: Double);
var Delay: Double; Due: Int64;
begin
  repeat
    Delay := Alvo - Segundos;
    if Delay <= 0 then Exit;
    Due := -Ceil(Delay * 10000000.0);
    if not SetWaitableTimer(FTemporizador, Due, 0, nil, nil, False) then raise EErroHIL.Create('Não foi possível programar o temporizador HIL.');
    if WaitForSingleObject(FTemporizador, INFINITE) <> WAIT_OBJECT_0 then raise EErroHIL.Create('Falha na espera do temporizador HIL.');
  until False;
end;
constructor TControladorHIL.Create(AProtocol: TSessaoProtocolo; AMotor: TBibliotecaMotor; AClock: TRelogioHIL);
begin
  inherited Create;
  FProtocolo := AProtocol; FMotor := AMotor; FRelogio := AClock;
  FDonoProtocolo := FProtocolo = nil; FDonoMotor := FMotor = nil; FDonoRelogio := FRelogio = nil;
  if FDonoProtocolo then FProtocolo := TSessaoProtocolo.Create;
  if FDonoMotor then FMotor := TBibliotecaMotor.Create;
  if FDonoRelogio then FRelogio := TRelogioHIL.Create;
end;
destructor TControladorHIL.Destroy;
begin
  if FExecutando then Encerrar(True);
  FLogger.Free; FMetricas.Free;
  if FDonoProtocolo then FProtocolo.Free;
  if FDonoMotor then FMotor.Free;
  if FDonoRelogio then FRelogio.Free;
  inherited Destroy;
end;
class function TControladorHIL.Padroes: TConfiguracaoHIL;
begin
  Result := Default(TConfiguracaoHIL);
  Result.NomePorta := 'COM11'; Result.NomeBiblioteca := 'motor_simulator.dll'; Result.ArquivoSaida := 'hil.csv';
  Result.ReferenciaRPM := 1500; Result.DuracaoS := 15; Result.PeriodoMs := 20;
  Result.Kp := 0.08; Result.Ki := 0.12; Result.Kd := 0.005;
  Result.PrazoComandoMs := 150; Result.EsperaInicialMs := 2000;
  Result.InstanteDegrauReferencia := -1; Result.InstanteDegrauCarga := -1; Result.RPMDegrauReferencia := 1000;
end;
class procedure TControladorHIL.ValidarConfiguracao(const Configuracao: TConfiguracaoHIL);
begin
  if not Finito(Configuracao.DuracaoS) or not Finito(Configuracao.PeriodoMs) or not Finito(Configuracao.TorqueCarga) or
     not Finito(Configuracao.InstanteDegrauReferencia) or not Finito(Configuracao.InstanteDegrauCarga) or not Finito(Configuracao.ValorDegrauCarga) then
    raise EErroHIL.Create('Os parâmetros devem ser finitos.');
  if (Configuracao.DuracaoS <= 0) or (Configuracao.DuracaoS > 600) then raise EErroHIL.Create('A duração deve ser maior que zero e no máximo 600 segundos.');
  if (Configuracao.PeriodoMs < 20) or (Configuracao.PeriodoMs > 200) then raise EErroHIL.Create('O período de comunicação deve estar entre 20 e 200 ms.');
  if (Configuracao.ReferenciaRPM < 0) or (Configuracao.ReferenciaRPM > 3000) or
     (Configuracao.RPMDegrauReferencia < 0) or (Configuracao.RPMDegrauReferencia > 3000) then raise EErroHIL.Create('A referência deve estar entre 0 e 3000 RPM.');
  if (Configuracao.PrazoComandoMs < 10) or (Configuracao.PrazoComandoMs > 150) then raise EErroHIL.Create('O prazo de comunicação deve estar entre 10 e 150 ms.');
  if Configuracao.EsperaInicialMs > 5000 then raise EErroHIL.Create('A espera inicial excede cinco segundos.');
  if ((Configuracao.InstanteDegrauReferencia <> -1) and ((Configuracao.InstanteDegrauReferencia < 0) or (Configuracao.InstanteDegrauReferencia >= Configuracao.DuracaoS))) or
     ((Configuracao.InstanteDegrauCarga <> -1) and ((Configuracao.InstanteDegrauCarga < 0) or (Configuracao.InstanteDegrauCarga >= Configuracao.DuracaoS))) then
    raise EErroHIL.Create('Os instantes dos eventos devem ser -1 (desativados) ou pertencer à sessão.');
  TSessaoProtocolo.ComandoPID(Configuracao.Kp, Configuracao.Ki, Configuracao.Kd);
end;
class function TControladorHIL.MedicaoInteira(RPM: Double): Integer;
begin
  if not Finito(RPM) then raise EErroHIL.Create('Velocidade do motor não finita.');
  if (RPM < 0) or (RPM > 3000) then raise EErroHIL.Create('A velocidade está fora da faixa de medição do firmware; não é permitido limitar artificialmente o modelo.');
  Result := Floor(RPM + 0.5);
end;
procedure TControladorHIL.VerificarMotor(Codigo: LongInt; const Operacao: string);
begin if Codigo <> MOTOR_OK then raise EErroHIL.CreateFmt('%s falhou: código Fortran %d.', [Operacao, Codigo]); end;
function TControladorHIL.SolicitarResposta(const Comando: RawByteString): RawByteString;
var Budget: Integer; Enviado: Double;
begin
  Budget := FConfiguracao.PrazoComandoMs;
  if FExecutando then begin
    Budget := Min(Budget, Floor((FUltimoEnvioMedicao + HIL_LIMITE_MEDICAO_S - FRelogio.Segundos) * 1000));
    if Budget <= 0 then raise EErroHIL.Create('O prazo de segurança da medição foi esgotado antes do comando.');
  end;
  Enviado := FRelogio.Segundos;
  try Result := FProtocolo.Solicitar(Comando, Budget);
  except on E: Exception do raise EErroHIL.CreateFmt('%s falhou (%s): %s', [Comando, E.ClassName, E.Message]); end;
  if FRelogio.Segundos - Enviado > Budget / 1000.0 + 0.001 then raise EErroHIL.Create('A operação serial excedeu o prazo disponível.');
end;
procedure TControladorHIL.ConferirResposta(const Comando, Resposta: RawByteString);
begin TSessaoProtocolo.ConferirResposta(SolicitarResposta(Comando), Resposta); end;
function TControladorHIL.EnviarMedicao(RPM: Integer): Double;
var Enviado, Previous: Double;
begin
  Enviado := FRelogio.Segundos; Previous := FUltimoEnvioMedicao;
  ConferirResposta('MEDICAO:' + IntToStr(RPM), 'OK:MEDICAO:' + IntToStr(RPM));
  Result := (FRelogio.Segundos - Previous) * 1000;
  if FExecutando and (Result >= HIL_LIMITE_MEDICAO_S * 1000) then raise EErroHIL.Create('O intervalo entre medições atingiu 400 ms; sessão interrompida.');
  FUltimoEnvioMedicao := Enviado;
end;
procedure TControladorHIL.LerMotor(out RPM, Corrente, Torque: Double);
begin
  RPM := 0; Corrente := 0; Torque := 0;
  VerificarMotor(FMotor.LerRPM(RPM), 'motor_ler_rpm'); VerificarMotor(FMotor.LerCorrente(Corrente), 'motor_ler_corrente');
  VerificarMotor(FMotor.LerTorque(Torque), 'motor_ler_torque');
  MedicaoInteira(RPM);
  if not Finito(Corrente) or not Finito(Torque) then raise EErroHIL.Create('Medição do motor não finita.');
end;
procedure TControladorHIL.AvancarPlanta(Alvo: Double);
var Delta: Double;
begin
  Delta := Alvo - FUltimaPlanta;
  if Delta < 0 then raise EErroHIL.Create('Relógio da planta não monotônico.');
  if Delta > 0 then begin
    if Delta > 1 then raise EErroHIL.Create('O intervalo da planta excedeu o limite do Fortran.');
    VerificarMotor(FMotor.Avancar(FCicloAtivo, Delta), 'motor_avancar');
    FSimTime := FSimTime + Delta; FUltimaPlanta := Alvo;
  end;
end;
procedure TControladorHIL.Encerrar(Falhou: Boolean);
var Estado: TTelemetriaFirmware; Terminal: TAmostraHIL;
begin
  if FLimpo then Exit;
  FLimpo := True; FExecutando := False; FCicloAtivo := 0; FStopConfirmed := False;
  if FProtocolo.Conectada then begin
    try
      TSessaoProtocolo.ConferirResposta(FProtocolo.Solicitar('PARAR', 150), 'OK:PARAR');
      TSessaoProtocolo.ConferirResposta(FProtocolo.Solicitar('LER_SAIDA', 150), 'SAIDA:0.000');
      Estado := TSessaoProtocolo.InterpretarEstado(FProtocolo.Solicitar('ESTADO', 150));
      if Estado.Executando then raise EErroHIL.Create('O controlador não parou.');
      FStopConfirmed := True;
    except on E: Exception do FErroEncerramento := 'Falha ao confirmar a parada: ' + E.Message; end;
  end else FErroEncerramento := 'Conexão serial indisponível; parada não confirmada. A proteção do firmware permanece como alternativa.';
  if Falhou or not FConfiguracao.ManterRecursos or not FStopConfirmed then
    try FProtocolo.Desconectar; except on E: Exception do FErroEncerramento := FErroEncerramento + ' Desconectar: ' + E.Message; end;
  if FLogger <> nil then begin
    try
      Terminal := FUltimaAmostra; Terminal.CicloAtivo := 0;
      Terminal.PeriodoCicloMs := 0; Terminal.VariacaoMs := 0; Terminal.TrabalhoMs := 0;
      Terminal.AtrasoMs := 0; Terminal.PrazoPerdido := 0;
      if FSessaoIniciada then Terminal.TempoReal := FRelogio.Segundos - FInicio;
      if Falhou or not FStopConfirmed then FLogger.EscreverAmostra(Terminal, 'falha') else FLogger.EscreverAmostra(Terminal, 'parado');
    except on E: Exception do FErroEncerramento := FErroEncerramento + ' CSV: ' + E.Message; end;
    try FLogger.Concluir;
    except on E: Exception do FErroEncerramento := FErroEncerramento + ' CSV fechar: ' + E.Message; end;
  end;
  if Falhou or not FConfiguracao.ManterRecursos or (FErroEncerramento <> '') then FMotor.Descarregar;
end;
function TControladorHIL.Cancelado: Boolean;
begin
  Result := FParadaSolicitada <> 0;
  if Assigned(FAoVerificarCancelamento) then Result := Result or FAoVerificarCancelamento();
end;
procedure TControladorHIL.AplicarAtualizacaoExterna;
var U: TAtualizacaoHIL; Velocidade, Corrente, Torque: Double;
begin
  if not Assigned(FAoAtualizar) then Exit;
  U := Default(TAtualizacaoHIL); FAoAtualizar(U);
  { Validar toda a atualização antes de alterar o controlador remoto ou a planta local. }
  if U.ReferenciaPendente and ((U.ReferenciaRPM < 0) or (U.ReferenciaRPM > 3000)) then
    raise EErroHIL.Create('A referência externa está fora da faixa de 0 a 3000 RPM.');
  if U.CargaPendente and not Finito(U.TorqueCarga) then raise EErroHIL.Create('A carga externa deve ser finita.');
  if U.ReferenciaPendente then begin
    AvancarPlanta(FRelogio.Segundos); LerMotor(Velocidade, Corrente, Torque);
    EnviarMedicao(MedicaoInteira(Velocidade));
    ConferirResposta('DEFINIR_RPM:' + IntToStr(U.ReferenciaRPM), 'OK:' + IntToStr(U.ReferenciaRPM));
    FReferencia := U.ReferenciaRPM;
  end;
  if U.CargaPendente then begin
    AvancarPlanta(FRelogio.Segundos);
    VerificarMotor(FMotor.DefinirCarga(U.TorqueCarga), 'motor_definir_carga externo'); FCarga := U.TorqueCarga;
  end;
end;
procedure TControladorHIL.Executar(const Configuracao: TConfiguracaoHIL);
var Estado: TTelemetriaFirmware; S: TAmostraHIL; Velocidade, Corrente, Torque, Alvo, UltimoFim, InstanteAtual, FimTrabalho: Double;
    Medicao: Integer; ReferenciaAplicada, CargaAplicada: Boolean;
begin
  if FFaultLatched then raise EErroHIL.Create('A falha está bloqueada. Crie um novo controlador para iniciar uma nova sessão explicitamente.');
  if FExecutando then raise EErroHIL.Create('Já existe uma sessão HIL em execução.');
  ValidarConfiguracao(Configuracao);
  FConfiguracao := Configuracao; FReferencia := Configuracao.ReferenciaRPM; FCarga := Configuracao.TorqueCarga;
  FErro := ''; FErroEncerramento := ''; FLimpo := False; FCicloAtivo := 0; FStopConfirmed := False; FSessaoIniciada := False;
  FUltimaAmostra := Default(TAmostraHIL); FUltimaAmostra.Referencia := FReferencia; FUltimaAmostra.Erro := FReferencia;
  FreeAndNil(FMetricas); FMetricas := TMetricasExecucao.Create; FreeAndNil(FLogger);
  try
    FMotor.Carregar(Configuracao.NomeBiblioteca);
    if FMotor.Versao <> '0.2.0' then raise EErroHIL.Create('Versão da biblioteca do motor incompatível.');
    VerificarMotor(FMotor.Inicializar(), 'motor_inicializar'); VerificarMotor(FMotor.Reiniciar, 'motor_reiniciar');
    VerificarMotor(FMotor.DefinirCarga(FCarga), 'motor_definir_carga');
    FLogger := TRegistradorDados.Create(TBibliotecaMotor.CaminhoAplicacao(Configuracao.ArquivoSaida));
    if not (Configuracao.ManterRecursos and FProtocolo.Conectada) then begin
      FProtocolo.Conectar(Configuracao.NomePorta);
      FRelogio.WaitUntil(FRelogio.Segundos + Configuracao.EsperaInicialMs / 1000.0);
      FProtocolo.Sincronizar;
    end;
    ConferirResposta('TESTAR', 'PRONTO'); ConferirResposta('VERSAO', 'VERSAO:0.5.0'); ConferirResposta('CRC16:123456789', 'CRC16:4B37');
    ConferirResposta('PARAR', 'OK:PARAR'); Estado := TSessaoProtocolo.InterpretarEstado(SolicitarResposta('ESTADO'));
    if Estado.Executando then raise EErroHIL.Create('O controlador deve estar parado antes da configuração.');
    ConferirResposta('DEFINIR_RPM:' + IntToStr(FReferencia), 'OK:' + IntToStr(FReferencia));
    ConferirResposta(TSessaoProtocolo.ComandoPID(Configuracao.Kp, Configuracao.Ki, Configuracao.Kd), 'OK:DEFINIR_PID');
    FUltimoEnvioMedicao := FRelogio.Segundos;
    EnviarMedicao(0);
    if Cancelado then begin
      Encerrar(False);
      if FErroEncerramento <> '' then raise EErroHIL.Create(FErroEncerramento);
      Exit;
    end;
    ConferirResposta('INICIAR', 'OK:INICIAR'); FExecutando := True;
    EnviarMedicao(0); { Renovar a medição durante a confirmação de INICIAR, sem reiniciar o histórico do PID. }
    Estado := TSessaoProtocolo.InterpretarEstado(SolicitarResposta('ESTADO'));
    if not Estado.Executando or (Estado.ReferenciaRPM <> FReferencia) then raise EErroHIL.Create('Falha ao confirmar o estado após iniciar.');
    FInicio := FRelogio.Segundos; FUltimaPlanta := FInicio; FSimTime := 0; UltimoFim := FInicio;
    FSessaoIniciada := True;
    ReferenciaAplicada := False; CargaAplicada := False;
    while (FRelogio.Segundos - FInicio < Configuracao.DuracaoS) and not Cancelado do begin
      InstanteAtual := FRelogio.Segundos;
      if InstanteAtual - FUltimoEnvioMedicao >= HIL_LIMITE_MEDICAO_S then raise EErroHIL.Create('O prazo da medição foi perdido antes do ciclo.');
      AvancarPlanta(InstanteAtual);
      AplicarAtualizacaoExterna;
      if not ReferenciaAplicada and (Configuracao.InstanteDegrauReferencia >= 0) and (InstanteAtual - FInicio >= Configuracao.InstanteDegrauReferencia) then begin
        LerMotor(Velocidade, Corrente, Torque);
        EnviarMedicao(MedicaoInteira(Velocidade)); { Uma troca de configuração não pode consumir todo o prazo de uma medição antiga. }
        ConferirResposta('DEFINIR_RPM:' + IntToStr(Configuracao.RPMDegrauReferencia), 'OK:' + IntToStr(Configuracao.RPMDegrauReferencia));
        FReferencia := Configuracao.RPMDegrauReferencia; ReferenciaAplicada := True;
      end;
      AvancarPlanta(FRelogio.Segundos); { Preservar a carga anterior durante a latência da configuração. }
      if not CargaAplicada and (Configuracao.InstanteDegrauCarga >= 0) and (InstanteAtual - FInicio >= Configuracao.InstanteDegrauCarga) then begin
        VerificarMotor(FMotor.DefinirCarga(Configuracao.ValorDegrauCarga), 'motor_definir_carga passo'); FCarga := Configuracao.ValorDegrauCarga; CargaAplicada := True;
      end;
      LerMotor(Velocidade, Corrente, Torque); Medicao := MedicaoInteira(Velocidade);
      S := Default(TAmostraHIL); S.IdadeMedicaoMs := EnviarMedicao(Medicao);
      Estado := TSessaoProtocolo.InterpretarTelemetria(SolicitarResposta('TELEMETRIA'));
      if not Estado.Executando or (Estado.ReferenciaRPM <> FReferencia) or (Estado.MedicaoRPM <> Medicao) then
        raise EErroHIL.Create('Estado, referência ou medição inesperados na telemetria. Não há reinício automático.');
      { Manter a última saída observada durante a latência serial. Nunca aplicar uma
        saída recém-recebida retroativamente ao intervalo já decorrido da planta. }
      AvancarPlanta(FRelogio.Segundos); FCicloAtivo := Estado.CicloAtivoPct;
      FimTrabalho := FRelogio.Segundos; Alvo := Min(UltimoFim + Configuracao.PeriodoMs / 1000, FInicio + Configuracao.DuracaoS);
      if Alvo > FRelogio.Segundos then FRelogio.WaitUntil(Alvo);
      InstanteAtual := FRelogio.Segundos; AvancarPlanta(InstanteAtual); LerMotor(Velocidade, Corrente, Torque);
      if InstanteAtual - FUltimoEnvioMedicao >= HIL_LIMITE_MEDICAO_S then raise EErroHIL.Create('O prazo da medição foi esgotado durante o ciclo.');
      S.TempoSimulado := FSimTime; S.TempoReal := InstanteAtual - FInicio; S.Referencia := FReferencia;
      S.Velocidade := Velocidade; S.Erro := FReferencia - Velocidade; S.CicloAtivo := FCicloAtivo; S.Corrente := Corrente; S.Torque := Torque; S.Carga := FCarga;
      S.PeriodoCicloMs := (InstanteAtual - UltimoFim) * 1000; S.VariacaoMs := S.PeriodoCicloMs - Configuracao.PeriodoMs;
      S.TrabalhoMs := (FimTrabalho - UltimoFim) * 1000; S.AtrasoMs := Max(0, (InstanteAtual - Alvo) * 1000);
      S.PrazoPerdido := Ord(S.AtrasoMs > 1.0); S.MedicaoRPM := Medicao;
      FUltimaAmostra := S; FMetricas.Add(S); FLogger.EscreverAmostra(S);
      if Assigned(FAoAmostrar) then FAoAmostrar(S);
      UltimoFim := InstanteAtual;
    end;
    Encerrar(False);
    if FErroEncerramento <> '' then raise EErroHIL.Create(FErroEncerramento);
  except on E: Exception do begin FFaultLatched := True; FErro := E.Message; Encerrar(True); raise; end; end;
end;
procedure TControladorHIL.SolicitarParada;
begin InterlockedExchange(FParadaSolicitada, 1); end;
function TControladorHIL.Resumo: TResumoHIL;
begin if FMetricas = nil then Result := Default(TResumoHIL) else Result := FMetricas.Resumo; end;
end.
