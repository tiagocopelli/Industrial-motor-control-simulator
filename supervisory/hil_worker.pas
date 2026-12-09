unit hil_worker;
{$mode objfpc}{$codepage utf8}{$H+}
interface
uses Windows, Classes, SysUtils, SyncObjs, Math, protocol, serial_comm,
  motor_api, hil_controller, data_logger;
const
  CAPACIDADE_COMANDOS = 32;
  CAPACIDADE_AMOSTRAS = 512;
  LIMITE_PONTOS_GRAFICO = 1500;
type
  TEstadoTrabalhador = (etDesconectado, etConectando, etPronto, etIniciando, etExecutando,
    etParando, etFalha, etEncerrado);
  TTipoComando = (tcConectar, tcIniciar, tcReiniciar, tcReferencia, tcCarga);
  TComandoTrabalhador = record Tipo: TTipoComando; Configuracao: TConfiguracaoHIL; end;
  TFilaComandos = class
  private
    FTrava: TCriticalSection;
    FItens: array[0..CAPACIDADE_COMANDOS-1] of TComandoTrabalhador;
    FInicio, FQuantidade: Integer;
  public
    constructor Create;
    destructor Destroy; override;
    function Enfileirar(const Item: TComandoTrabalhador): Boolean;
    function Desenfileirar(out Item: TComandoTrabalhador): Boolean;
    procedure Limpar;
  end;
  TVetorAmostras = array of TAmostraHIL;
  TInstantaneoTrabalhador = record
    Estado: TEstadoTrabalhador;
    Sessao: Integer;
    PossuiAmostra, ParadaConfirmada, FalhaBloqueada, ConectouAlgumaVez: Boolean;
    Amostra: TAmostraHIL;
    Resumo: TResumoHIL;
    CicloAtivoVirtual: Double;
    Firmware, VersaoMotor, SituacaoCRC, CaminhoCSV, Detalhe: string;
    AmostrasDescartadas: Integer;
  end;
  TDisponibilidadeControles = record
    Conectar, Desconectar, Iniciar, Parar, Reiniciar, AtualizacaoAtiva, Configuracoes, ExportarCSV: Boolean;
  end;
  TRepositorioInstantaneos = class
  private
    FTrava: TCriticalSection;
    FInstantaneo: TInstantaneoTrabalhador;
    FItens: array[0..CAPACIDADE_AMOSTRAS-1] of TAmostraHIL;
    FInicio, FQuantidade: Integer;
    FRegistro: TStringList;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Publicar(const Instantaneo: TInstantaneoTrabalhador);
    function Ler: TInstantaneoTrabalhador;
    procedure AdicionarAmostra(const Amostra: TAmostraHIL);
    procedure Extrair(out Amostras: TVetorAmostras; Registrar: TStrings; out Instantaneo: TInstantaneoTrabalhador);
    procedure LimparAmostras;
    procedure MarcarParada(IncluirPronto: Boolean);
    procedure Registrar(const Texto: string);
  end;
  { Sem referências LCL. Todas as operações seriais/DLL e as funções de retorno
    do controlador são executadas neste trabalhador. A GUI só usa a fila,
    solicitações de cancelamento e cópias dos instantâneos. }
  TTrabalhadorHIL = class(TThread)
  private
    FFila: TFilaComandos;
    FRepositorio: TRepositorioInstantaneos;
    FBarreira: TCriticalSection;
    FDespertar: THandle;
    FCancelar, FDesconectar, FSair: LongInt;
    FIniciado: Boolean;
    FProtocolo: TSessaoProtocolo;
    FMotor: TBibliotecaMotor;
    FRelogio: TRelogioHIL;
    FControlador: TControladorHIL;
    FInstantaneo: TInstantaneoTrabalhador;
    FUltimoResumo: Double;
    procedure ConectarSessao(const Configuracao: TConfiguracaoHIL);
    procedure ExecutarSessao(const Configuracao: TConfiguracaoHIL);
    procedure ReiniciarSessao;
    procedure LiberarRecursos;
    procedure ConfirmarParada;
    procedure RegistrarFalha(const TextoMensagem: string);
    procedure DefinirEstado(Estado: TEstadoTrabalhador; const Detalhe: string);
    procedure AoAmostrar(const Amostra: TAmostraHIL);
    procedure AoAtualizar(out Update: TAtualizacaoHIL);
    function FoiCancelado: Boolean;
  protected
    procedure Execute; override;
  public
    { Dependências injetadas transferem sua propriedade e são liberadas nesta tarefa. }
    constructor Create(AProtocol: TSessaoProtocolo = nil; AMotor: TBibliotecaMotor = nil;
      AClock: TRelogioHIL = nil);
    destructor Destroy; override;
    procedure Start; reintroduce;
    class procedure ValidarConfiguracaoGUI(const Configuracao: TConfiguracaoHIL; VerificarSaida: Boolean = True); static;
    function EnviarSolicitacao(Tipo: TTipoComando; const Configuracao: TConfiguracaoHIL): Boolean;
    procedure SolicitarParada(Desconectar: Boolean = False);
    procedure SolicitarSaida;
    property Repositorio: TRepositorioInstantaneos read FRepositorio;
  end;
function TextoEstado(Estado: TEstadoTrabalhador): string;
function PodeIniciar(const Instantaneo: TInstantaneoTrabalhador): Boolean;
function ControlesPara(const Instantaneo: TInstantaneoTrabalhador): TDisponibilidadeControles;
implementation
function TextoEstado(Estado: TEstadoTrabalhador): string;
const Names: array[TEstadoTrabalhador] of string = ('DESCONECTADO','CONECTANDO','PRONTO',
  'INICIANDO','EM_EXECUCAO','PARANDO','FALHA BLOQUEADA','ENCERRADO');
begin Result := Names[Estado]; end;
function PodeIniciar(const Instantaneo: TInstantaneoTrabalhador): Boolean;
begin Result := (Instantaneo.Estado = etPronto) and Instantaneo.ParadaConfirmada and not Instantaneo.FalhaBloqueada; end;
function ControlesPara(const Instantaneo: TInstantaneoTrabalhador): TDisponibilidadeControles;
begin
  Result.Conectar := Instantaneo.Estado = etDesconectado;
  Result.Desconectar := Instantaneo.Estado in [etPronto,etConectando,etIniciando,etExecutando];
  Result.Iniciar := PodeIniciar(Instantaneo);
  Result.Parar := Instantaneo.Estado in [etIniciando,etExecutando];
  Result.Configuracoes := not (Instantaneo.Estado in [etConectando,etIniciando,etExecutando,etParando]);
  Result.Reiniciar := Instantaneo.Estado in [etDesconectado,etPronto,etFalha];
  Result.AtualizacaoAtiva := Instantaneo.Estado = etExecutando;
  Result.ExportarCSV := Result.Configuracoes and (Instantaneo.CaminhoCSV <> '');
end;
constructor TFilaComandos.Create;
begin inherited Create; FTrava := TCriticalSection.Create; end;
destructor TFilaComandos.Destroy;
begin FTrava.Free; inherited Destroy; end;
function TFilaComandos.Enfileirar(const Item: TComandoTrabalhador): Boolean;
begin
  FTrava.Acquire;
  try
    Result := FQuantidade < CAPACIDADE_COMANDOS;
    if Result then begin FItens[(FInicio+FQuantidade) mod CAPACIDADE_COMANDOS] := Item; Inc(FQuantidade); end;
  finally FTrava.Release; end;
end;
function TFilaComandos.Desenfileirar(out Item: TComandoTrabalhador): Boolean;
begin
  FTrava.Acquire;
  try
    Result := FQuantidade > 0;
    if Result then begin
      Item := FItens[FInicio]; FItens[FInicio] := Default(TComandoTrabalhador);
      FInicio := (FInicio+1) mod CAPACIDADE_COMANDOS; Dec(FQuantidade);
    end else Item := Default(TComandoTrabalhador);
  finally FTrava.Release; end;
end;
procedure TFilaComandos.Limpar;
var Item: TComandoTrabalhador;
begin while Desenfileirar(Item) do ; end;
constructor TRepositorioInstantaneos.Create;
begin inherited Create; FTrava := TCriticalSection.Create; FRegistro := TStringList.Create; end;
destructor TRepositorioInstantaneos.Destroy;
begin FRegistro.Free; FTrava.Free; inherited Destroy; end;
procedure TRepositorioInstantaneos.Publicar(const Instantaneo: TInstantaneoTrabalhador);
var Dropped: Integer;
begin
  FTrava.Acquire;
  try
    Dropped := FInstantaneo.AmostrasDescartadas;
    if Instantaneo.Sessao <> FInstantaneo.Sessao then Dropped := 0;
    FInstantaneo := Instantaneo; FInstantaneo.AmostrasDescartadas := Dropped;
  finally FTrava.Release; end;
end;
function TRepositorioInstantaneos.Ler: TInstantaneoTrabalhador;
begin FTrava.Acquire; try Result := FInstantaneo; finally FTrava.Release; end; end;
procedure TRepositorioInstantaneos.AdicionarAmostra(const Amostra: TAmostraHIL);
begin
  ValidarAmostra(Amostra);
  FTrava.Acquire;
  try
    if FQuantidade = CAPACIDADE_AMOSTRAS then begin
      FInicio := (FInicio+1) mod CAPACIDADE_AMOSTRAS; Dec(FQuantidade); Inc(FInstantaneo.AmostrasDescartadas);
    end;
    FItens[(FInicio+FQuantidade) mod CAPACIDADE_AMOSTRAS] := Amostra; Inc(FQuantidade);
  finally FTrava.Release; end;
end;
procedure TRepositorioInstantaneos.LimparAmostras;
begin FTrava.Acquire; try FInicio := 0; FQuantidade := 0; finally FTrava.Release; end; end;
procedure TRepositorioInstantaneos.MarcarParada(IncluirPronto: Boolean);
begin
  FTrava.Acquire;
  try
    if (FInstantaneo.Estado in [etConectando,etIniciando,etExecutando]) or
      (IncluirPronto and (FInstantaneo.Estado = etPronto)) then begin
      FInstantaneo.Estado := etParando; FInstantaneo.Detalhe := 'Cancelamento solicitado; aguardando a confirmação de parada remota.';
    end;
  finally FTrava.Release; end;
end;
procedure TRepositorioInstantaneos.Extrair(out Amostras: TVetorAmostras; Registrar: TStrings; out Instantaneo: TInstantaneoTrabalhador);
var I: Integer;
begin
  FTrava.Acquire;
  try
    Instantaneo := FInstantaneo;
    SetLength(Amostras, FQuantidade);
    for I := 0 to FQuantidade-1 do Amostras[I] := FItens[(FInicio+I) mod CAPACIDADE_AMOSTRAS];
    FQuantidade := 0; FInicio := 0;
    Registrar.Assign(FRegistro); FRegistro.Clear;
  finally FTrava.Release; end;
end;
procedure TRepositorioInstantaneos.Registrar(const Texto: string);
begin
  FTrava.Acquire;
  try
    if FRegistro.Count >= 256 then FRegistro.Delete(0);
    FRegistro.Add(FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz', Now)+'  '+Texto);
  finally FTrava.Release; end;
end;
constructor TTrabalhadorHIL.Create(AProtocol: TSessaoProtocolo; AMotor: TBibliotecaMotor; AClock: TRelogioHIL);
begin
  inherited Create(True); FreeOnTerminate := False;
  FBarreira := TCriticalSection.Create; FFila := TFilaComandos.Create; FRepositorio := TRepositorioInstantaneos.Create;
  FProtocolo := AProtocol; FMotor := AMotor; FRelogio := AClock;
  FDespertar := CreateEvent(nil, False, False, nil);
  if FDespertar = 0 then raise Exception.Create('Não foi possível criar o evento do trabalhador.');
  FInstantaneo.Estado := etDesconectado; FInstantaneo.Detalhe := 'Conecte explicitamente para executar os diagnósticos iniciais.';
  FInstantaneo.SituacaoCRC := 'N/D'; FRepositorio.Publicar(FInstantaneo);
  FInstantaneo.Firmware := 'N/D'; FInstantaneo.VersaoMotor := 'N/D'; FRepositorio.Publicar(FInstantaneo);
end;
destructor TTrabalhadorHIL.Destroy;
begin
  { O formulário chama após Finished. Também encerra com segurança se nunca foi iniciado. }
  SolicitarSaida; Start; WaitFor;
  if FDespertar <> 0 then CloseHandle(FDespertar);
  FFila.Free; FRepositorio.Free; FBarreira.Free; inherited Destroy;
end;
procedure TTrabalhadorHIL.Start;
begin
  if not FIniciado then begin FIniciado := True; inherited Start; end;
end;
class procedure TTrabalhadorHIL.ValidarConfiguracaoGUI(const Configuracao: TConfiguracaoHIL; VerificarSaida: Boolean);
var Path: string;
begin
  TControladorHIL.ValidarConfiguracao(Configuracao);
  TPortaSerial.CaminhoDispositivo(Configuracao.NomePorta);
  if VerificarSaida then begin
    Path := TBibliotecaMotor.CaminhoAplicacao(Configuracao.ArquivoSaida);
    if FileExists(Path) then raise EErroHIL.Create('O CSV já existe. Escolha um novo arquivo de saída.');
    if not DirectoryExists(ExtractFileDir(Path)) then raise EErroHIL.Create('A pasta de saída do CSV não existe.');
  end;
end;
function TTrabalhadorHIL.EnviarSolicitacao(Tipo: TTipoComando; const Configuracao: TConfiguracaoHIL): Boolean;
var Item: TComandoTrabalhador; S: TInstantaneoTrabalhador; Permitido: Boolean;
begin
  if Tipo = tcIniciar then ValidarConfiguracaoGUI(Configuracao);
  if (Tipo = tcReferencia) and ((Configuracao.ReferenciaRPM < 0) or (Configuracao.ReferenciaRPM > 3000)) then
    raise EErroHIL.Create('A referência deve estar entre 0 e 3000 RPM.');
  if (Tipo = tcCarga) and not Finito(Configuracao.TorqueCarga) then raise EErroHIL.Create('A carga deve ser finita.');
  if Tipo = tcConectar then TPortaSerial.CaminhoDispositivo(Configuracao.NomePorta);
  FBarreira.Acquire;
  try
    S := FRepositorio.Ler;
    case Tipo of
      tcConectar: Permitido := S.Estado = etDesconectado;
      tcIniciar: Permitido := PodeIniciar(S);
      tcReiniciar: Permitido := S.Estado in [etDesconectado, etPronto, etFalha];
      tcReferencia, tcCarga: Permitido := S.Estado = etExecutando;
    end;
    Result := Permitido and (FSair = 0) and not Finished;
    if Result then begin
      Item.Tipo := Tipo; Item.Configuracao := Configuracao; Result := FFila.Enfileirar(Item);
      if Result and (Tipo in [tcConectar, tcIniciar, tcReiniciar]) then begin
        InterlockedExchange(FCancelar, 0);
        if Tipo = tcConectar then begin
          S.ParadaConfirmada := False; S.Firmware := 'N/D'; S.VersaoMotor := 'N/D'; S.SituacaoCRC := 'N/D';
        end;
        if Tipo in [tcIniciar,tcReiniciar] then begin
          S.PossuiAmostra := False; S.Resumo := Default(TResumoHIL); S.CicloAtivoVirtual := 0;
        end;
        if Tipo = tcConectar then S.Estado := etConectando else S.Estado := etIniciando;
        FRepositorio.Publicar(S); { Desabilitar imediatamente os envios duplicados na interface. }
      end;
      if Result then SetEvent(FDespertar);
    end;
  finally FBarreira.Release; end;
end;
procedure TTrabalhadorHIL.SolicitarParada(Desconectar: Boolean);
begin
  InterlockedExchange(FCancelar, 1);
  if Desconectar then InterlockedExchange(FDesconectar, 1);
  if FRepositorio <> nil then FRepositorio.MarcarParada(Desconectar);
  if FDespertar <> 0 then SetEvent(FDespertar);
end;
procedure TTrabalhadorHIL.SolicitarSaida;
begin InterlockedExchange(FSair, 1); SolicitarParada(True); end;
function TTrabalhadorHIL.FoiCancelado: Boolean;
begin Result := (FCancelar <> 0) or (FSair <> 0); end;
procedure TTrabalhadorHIL.DefinirEstado(Estado: TEstadoTrabalhador; const Detalhe: string);
begin
  FInstantaneo.Estado := Estado; FInstantaneo.Detalhe := Detalhe;
  FRepositorio.Publicar(FInstantaneo); FRepositorio.Registrar(TextoEstado(Estado)+': '+Detalhe);
end;
procedure TTrabalhadorHIL.ConfirmarParada;
var Estado: TTelemetriaFirmware;
begin
  FInstantaneo.CicloAtivoVirtual := 0;
  if (FProtocolo = nil) or not FProtocolo.Conectada then Exit;
  FInstantaneo.ParadaConfirmada := False;
  TSessaoProtocolo.ConferirResposta(FProtocolo.Solicitar('PARAR',150), 'OK:PARAR');
  TSessaoProtocolo.ConferirResposta(FProtocolo.Solicitar('LER_SAIDA',150), 'SAIDA:0.000');
  Estado := TSessaoProtocolo.InterpretarEstado(FProtocolo.Solicitar('ESTADO',150));
  if Estado.Executando then raise EErroHIL.Create('A parada remota não foi confirmada.');
  FInstantaneo.ParadaConfirmada := True;
end;
procedure TTrabalhadorHIL.LiberarRecursos;
begin
  try ConfirmarParada;
  finally
    if FProtocolo <> nil then FProtocolo.Desconectar;
    if FMotor <> nil then FMotor.Descarregar;
  end;
end;
procedure TTrabalhadorHIL.RegistrarFalha(const TextoMensagem: string);
var Detalhe: string;
begin
  Detalhe := TextoMensagem; FInstantaneo.FalhaBloqueada := True; FInstantaneo.CicloAtivoVirtual := 0;
  try LiberarRecursos; except on E: Exception do Detalhe := Detalhe+' Encerramento: '+E.Message; end;
  if not FInstantaneo.ParadaConfirmada then Detalhe := Detalhe+' PARADA REMOTA NÃO CONFIRMADA; a proteção do firmware é a alternativa.';
  FFila.Limpar; DefinirEstado(etFalha, Detalhe);
end;
procedure TTrabalhadorHIL.ConectarSessao(const Configuracao: TConfiguracaoHIL);
begin
  FInstantaneo.ParadaConfirmada := False;
  FInstantaneo.Firmware := 'N/D'; FInstantaneo.VersaoMotor := 'N/D'; FInstantaneo.SituacaoCRC := 'N/D';
  DefinirEstado(etConectando, 'Abrindo a porta serial e verificando firmware / planta / CRC16.');
  FMotor.Carregar(Configuracao.NomeBiblioteca);
  FInstantaneo.VersaoMotor := FMotor.Versao;
  if FInstantaneo.VersaoMotor <> '0.2.0' then raise EErroHIL.Create('Biblioteca do motor incompatível.');
  if FMotor.Inicializar <> MOTOR_OK then raise EErroHIL.Create('Falha na inicialização do motor.');
  FProtocolo.Conectar(Configuracao.NomePorta);
  FInstantaneo.ConectouAlgumaVez := True;
  FRelogio.WaitUntil(FRelogio.Segundos + Configuracao.EsperaInicialMs/1000);
  FProtocolo.Sincronizar;
  TSessaoProtocolo.ConferirResposta(FProtocolo.Solicitar('TESTAR',150), 'PRONTO');
  TSessaoProtocolo.ConferirResposta(FProtocolo.Solicitar('VERSAO',150), 'VERSAO:0.5.0');
  FInstantaneo.Firmware := '0.5.0';
  TSessaoProtocolo.ConferirResposta(FProtocolo.Solicitar('CRC16:123456789',150), 'CRC16:4B37');
  FInstantaneo.SituacaoCRC := 'APROVADO / 4B37'; ConfirmarParada;
  DefinirEstado(etPronto, 'Diagnósticos aprovados. Parada remota confirmada. É necessário iniciar explicitamente.');
end;
procedure TTrabalhadorHIL.ReiniciarSessao;
begin
  if FProtocolo.Conectada then begin
    ConfirmarParada;
    TSessaoProtocolo.ConferirResposta(FProtocolo.Solicitar('REINICIAR_PID',150), 'OK:REINICIAR_PID');
    TSessaoProtocolo.ConferirResposta(FProtocolo.Solicitar('DEFINIR_RPM:0',150), 'OK:0');
    TSessaoProtocolo.ConferirResposta(FProtocolo.Solicitar('MEDICAO:0',150), 'OK:MEDICAO:0');
    if FMotor.Reiniciar <> MOTOR_OK then raise EErroHIL.Create('Falha ao reiniciar o motor.');
  end;
  FInstantaneo.PossuiAmostra := False; FInstantaneo.Resumo := Default(TResumoHIL);
  FInstantaneo.Amostra := Default(TAmostraHIL); FInstantaneo.CaminhoCSV := ''; FInstantaneo.CicloAtivoVirtual := 0;
  FInstantaneo.FalhaBloqueada := False; Inc(FInstantaneo.Sessao); FRepositorio.LimparAmostras;
  if FProtocolo.Conectada then DefinirEstado(etPronto, 'Estado reiniciado. Parada remota confirmada.')
  else DefinirEstado(etDesconectado, 'Falha reconhecida / estado limpo. Reconecte explicitamente.');
end;
procedure TTrabalhadorHIL.AoAmostrar(const Amostra: TAmostraHIL);
begin
  FInstantaneo.Amostra := Amostra; FInstantaneo.PossuiAmostra := True;
  FInstantaneo.CicloAtivoVirtual := Amostra.CicloAtivo;
  if FoiCancelado then FInstantaneo.Estado := etParando else FInstantaneo.Estado := etExecutando;
  FInstantaneo.ParadaConfirmada := False;
  if Amostra.TempoReal - FUltimoResumo >= 0.2 then begin
    FInstantaneo.Resumo := FControlador.Resumo; FUltimoResumo := Amostra.TempoReal;
  end;
  FRepositorio.Publicar(FInstantaneo); FRepositorio.AdicionarAmostra(Amostra);
end;
procedure TTrabalhadorHIL.AoAtualizar(out Update: TAtualizacaoHIL);
var Item: TComandoTrabalhador;
begin
  Update := Default(TAtualizacaoHIL);
  { No máximo uma operação externa por ciclo limita o tráfego de configuração. }
  if FFila.Desenfileirar(Item) then case Item.Tipo of
    tcReferencia: begin
      Update.ReferenciaPendente := True; Update.ReferenciaRPM := Item.Configuracao.ReferenciaRPM;
      FRepositorio.Registrar('Aplicando referência enfileirada: '+IntToStr(Update.ReferenciaRPM)+' RPM.');
    end;
    tcCarga: begin
      Update.CargaPendente := True; Update.TorqueCarga := Item.Configuracao.TorqueCarga;
      FRepositorio.Registrar('Aplicando carga enfileirada: '+FloatToStr(Update.TorqueCarga, FormatoDecimal)+' N.m.');
    end;
    else raise EErroHIL.Create('Comando inesperado durante a execução HIL.');
  end;
end;
procedure TTrabalhadorHIL.ExecutarSessao(const Configuracao: TConfiguracaoHIL);
var RunConfig: TConfiguracaoHIL;
begin
  FFila.Limpar;
  FInstantaneo.PossuiAmostra := False; FInstantaneo.Amostra := Default(TAmostraHIL);
  FInstantaneo.Resumo := Default(TResumoHIL); FInstantaneo.CicloAtivoVirtual := 0;
  FInstantaneo.ParadaConfirmada := False;
  FInstantaneo.CaminhoCSV := '';
  Inc(FInstantaneo.Sessao); FRepositorio.LimparAmostras; FUltimoResumo := 0;
  DefinirEstado(etIniciando, 'Validando a configuração da nova sessão.');
  ValidarConfiguracaoGUI(Configuracao);
  FInstantaneo.CaminhoCSV := TBibliotecaMotor.CaminhoAplicacao(Configuracao.ArquivoSaida);
  DefinirEstado(etIniciando, 'Preparando a sessão HIL. CSV: '+FInstantaneo.CaminhoCSV);
  RunConfig := Configuracao; RunConfig.ManterRecursos := True;
  FControlador := TControladorHIL.Create(FProtocolo, FMotor, FRelogio);
  try
    FControlador.AoAmostrar := @AoAmostrar; FControlador.AoAtualizar := @AoAtualizar;
    FControlador.AoVerificarCancelamento := @FoiCancelado;
    try FControlador.Executar(RunConfig);
    finally
      FInstantaneo.Resumo := FControlador.Resumo;
      FInstantaneo.ParadaConfirmada := FControlador.ParadaConfirmada;
      FInstantaneo.CicloAtivoVirtual := FControlador.CicloAtivoVirtual;
    end;
    FFila.Limpar;
    if not FInstantaneo.ParadaConfirmada then raise EErroHIL.Create('A parada remota não foi confirmada ao final da sessão.');
    DefinirEstado(etPronto, 'Sessão concluída. Parada remota e saída zerada confirmadas. CSV salvo.');
  finally FreeAndNil(FControlador); end;
end;
procedure TTrabalhadorHIL.Execute;
var Item: TComandoTrabalhador; WaitResult: DWORD;
begin
  { Uma falha no construtor ou a destruição antes de Start não deve deixar uma
    tarefa nativa suspensa. Nenhuma porta serial é aberta neste caminho. }
  if (FFila = nil) or (FRepositorio = nil) or (FBarreira = nil) or (FDespertar = 0) then begin
    FProtocolo.Free; FMotor.Free; FRelogio.Free; Exit;
  end;
  try
    if FProtocolo = nil then FProtocolo := TSessaoProtocolo.Create;
    if FMotor = nil then FMotor := TBibliotecaMotor.Create;
    if FRelogio = nil then FRelogio := TRelogioHIL.Create;
    while FSair = 0 do begin
      try
        if FDesconectar <> 0 then begin
          FFila.Limpar; LiberarRecursos;
          if FInstantaneo.FalhaBloqueada then DefinirEstado(etFalha, 'Desconectado. A falha permanece bloqueada; reinicie para reconhecer.')
          else DefinirEstado(etDesconectado, 'Desconectado. A última confirmação de parada é exibida separadamente.');
          InterlockedExchange(FDesconectar, 0);
        end;
        if FFila.Desenfileirar(Item) then begin
          case Item.Tipo of
            tcConectar: ConectarSessao(Item.Configuracao);
            tcIniciar: ExecutarSessao(Item.Configuracao);
            tcReiniciar: ReiniciarSessao;
            else raise EErroHIL.Create('Comandos em tempo real exigem o estado EM EXECUÇÃO.');
          end;
        end else begin
          WaitResult := WaitForSingleObject(FDespertar, 500);
          if WaitResult = WAIT_FAILED then raise EErroHIL.Create('Falha na espera do trabalhador.');
          if (WaitResult = WAIT_TIMEOUT) and (FInstantaneo.Estado = etPronto) then
            TSessaoProtocolo.ConferirResposta(FProtocolo.Solicitar('TESTAR',150), 'PRONTO');
        end;
      except on E: Exception do RegistrarFalha(E.ClassName+': '+E.Message); end;
    end;
    try LiberarRecursos; except on E: Exception do RegistrarFalha('Encerrando: '+E.Message); end;
    DefinirEstado(etEncerrado, 'Recursos do trabalhador liberados.');
  except on E: Exception do RegistrarFalha('Inicialização do trabalhador: '+E.Message); end;
  FProtocolo.Free; FMotor.Free; FRelogio.Free;
end;
end.
