unit serial_comm;

{$mode objfpc}{$codepage utf8}{$H+}
{$IFNDEF WIN64}{$FATAL This unit requires Windows Win64}{$ENDIF}

interface

uses Windows, SysUtils;

const
  SERIAL_MAX_COMANDO = 64;
  SERIAL_MAX_RESPOSTA = 1024;
  SERIAL_PRAZO_PADRAO_MS = 2000;

type
  EErroSerial = class(Exception);
  EPrazoSerialExpirado = class(EErroSerial);
  EErroProtocoloSerial = class(EErroSerial);
  EErroESerial = class(EErroSerial)
  private
    FErroWindows: DWORD;
  public
    constructor CriarErroES(const Operacao, Porta: string; Codigo: DWORD);
    property ErroWindows: DWORD read FErroWindows;
  end;

  { Uma única tarefa proprietária deve serializar todas as operações, inclusive o fechamento.
    Métodos protegidos permitem testes determinísticos sem hardware. }
  TPortaSerial = class
  private
    FIdentificador: THandle;
    FNomePorta: string;
    FMemoria: array[0..255] of Byte;
    FPosicao, FQuantidade: Integer;
    FLinha: RawByteString;
    FDescartar, FASCIIInvalido: Boolean;
    function ObterAberta: Boolean;
    procedure ExigirAberta;
    procedure LimparAnalisador;
    function PrazoFinal(PrazoMs: DWORD): QWord;
    function TempoRestante(InstanteFinal: QWord): DWORD;
    function Transferir(Buffer: Pointer; Count, EsperaMs: DWORD; Writing: Boolean): DWORD;
    procedure VerificarComunicacao;
    procedure EscreverComando(const Comando: RawByteString; InstanteFinal: QWord);
    function LerAte(out Line: RawByteString; InstanteFinal: QWord): Boolean;
  protected
    procedure LancarErroES(const Operacao: string; Codigo: DWORD);
    class procedure AplicarConfiguracaoObrigatoria(var Configuracao: TDCB); static;
    function AbrirDispositivo(const DeviceName: UnicodeString): THandle; virtual;
    procedure ConfigurarDispositivo; virtual;
    procedure FecharDispositivo; virtual;
    procedure DescartarDispositivo; virtual;
    function LerBloco(Buffer: Pointer; Count, EsperaMs: DWORD): DWORD; virtual;
    function EscreverBloco(Buffer: Pointer; Count, EsperaMs: DWORD): DWORD; virtual;
    function RelogioMs: QWord; virtual;
    procedure Pausar(Ms: DWORD); virtual;
  public
    constructor Create;
    destructor Destroy; override;
    class function CaminhoDispositivo(const Porta: string): UnicodeString; static;
    procedure Abrir(const Porta: string);
    procedure Fechar;
    procedure DescartarEntrada;
    procedure EnviarComando(const Comando: RawByteString; PrazoMs: DWORD = SERIAL_PRAZO_PADRAO_MS);
    function TentarLerLinha(out Line: RawByteString; PrazoMs: DWORD = SERIAL_PRAZO_PADRAO_MS): Boolean;
    function LerLinha(PrazoMs: DWORD = SERIAL_PRAZO_PADRAO_MS): RawByteString;
    function TrocarMensagem(const Comando: RawByteString; PrazoMs: DWORD = SERIAL_PRAZO_PADRAO_MS): RawByteString;
    property EstaAberta: Boolean read ObterAberta;
    property NomePorta: string read FNomePorta;
  end;

implementation

constructor EErroESerial.CriarErroES(const Operacao, Porta: string; Codigo: DWORD);
begin
  FErroWindows := Codigo;
  inherited CreateFmt('%s em %s falhou (erro Windows %d: %s).',
    [Operacao, Porta, Codigo, SysErrorMessage(Codigo)]);
end;

constructor TPortaSerial.Create;
begin
  inherited Create;
  FIdentificador := INVALID_HANDLE_VALUE;
end;

destructor TPortaSerial.Destroy;
begin
  Fechar;
  inherited Destroy;
end;

class function TPortaSerial.CaminhoDispositivo(const Porta: string): UnicodeString;
var Nome: string; I, Numero: Integer;
begin
  Nome := UpperCase(Trim(Porta));
  if (Length(Nome) < 4) or (Length(Nome) > 8) or (Copy(Nome, 1, 3) <> 'COM') then
    raise EErroSerial.Create('Informe o nome da porta, por exemplo COM11.');
  for I := 4 to Length(Nome) do
    if not (Nome[I] in ['0'..'9']) then raise EErroSerial.Create('Número de porta COM inválido.');
  if not TryStrToInt(Copy(Nome, 4, MaxInt), Numero) then raise EErroSerial.Create('Número de porta COM inválido.');
  if (Numero < 1) or (Numero > 65535) then raise EErroSerial.Create('O número da porta COM deve estar entre 1 e 65535.');
  Result := UnicodeString('\\.\COM' + IntToStr(Numero));
end;

function TPortaSerial.ObterAberta: Boolean;
begin
  Result := FIdentificador <> INVALID_HANDLE_VALUE;
end;

procedure TPortaSerial.ExigirAberta;
begin
  if not EstaAberta then raise EErroSerial.Create('A porta serial não está aberta.');
end;

procedure TPortaSerial.LimparAnalisador;
begin
  FPosicao := 0;
  FQuantidade := 0;
  FLinha := '';
  FDescartar := False;
  FASCIIInvalido := False;
end;

procedure TPortaSerial.LancarErroES(const Operacao: string; Codigo: DWORD);
begin
  Fechar;
  raise EErroESerial.CriarErroES(Operacao, FNomePorta, Codigo);
end;

function TPortaSerial.AbrirDispositivo(const DeviceName: UnicodeString): THandle;
begin
  Result := CreateFileW(PWideChar(DeviceName), GENERIC_READ or GENERIC_WRITE,
    0, nil, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL or FILE_FLAG_OVERLAPPED, 0);
end;

class procedure TPortaSerial.AplicarConfiguracaoObrigatoria(var Configuracao: TDCB);
begin
  Configuracao.DCBlength := SizeOf(Configuracao);
  Configuracao.BaudRate := 115200;
  Configuracao.ByteSize := 8;
  Configuracao.Parity := NOPARITY;
  Configuracao.StopBits := ONESTOPBIT;
  { Somente fBinary é habilitado. Desabilitar verificação de paridade, controle
    de fluxo CTS/DSR e XON/XOFF, negociações DTR/RTS, sensibilidade DSR e aborto
    por erro. DTR e RTS ficam desativados; as entradas de reinício e gravação
    ativas em nível baixo da ponte USB permanecem em nível alto. }
  Configuracao.flags := bm_DCB_fBinary;
  Configuracao.wReserved := 0;
  Configuracao.wReserved1 := 0;
  Configuracao.XonLim := 0;
  Configuracao.XoffLim := 0;
  Configuracao.XonChar := #17;
  Configuracao.XoffChar := #19;
  Configuracao.ErrorChar := #0;
  Configuracao.EofChar := #0;
  Configuracao.EvtChar := #0;
end;

procedure TPortaSerial.ConfigurarDispositivo;
var Configuracao: TDCB; Expiracoes: TCommTimeouts;
begin
  Configuracao := Default(TDCB);
  Configuracao.DCBlength := SizeOf(Configuracao);
  if not GetCommState(FIdentificador, Configuracao) then LancarErroES('GetCommState', GetLastError);
  AplicarConfiguracaoObrigatoria(Configuracao);
  if not SetCommState(FIdentificador, Configuracao) then LancarErroES('SetCommState', GetLastError);
  if not EscapeCommFunction(FIdentificador, CLRDTR) then LancarErroES('CLRDTR', GetLastError);
  if not EscapeCommFunction(FIdentificador, CLRRTS) then LancarErroES('CLRRTS', GetLastError);
  { A espera pelo evento de E/S sobreposta controla o prazo. Os prazos nativos
    zerados permitem a ReadFile aguardar a quantidade pedida ou cancelamento explícito. }
  Expiracoes := Default(TCommTimeouts);
  if not SetCommTimeouts(FIdentificador, Expiracoes) then LancarErroES('SetCommTimeouts', GetLastError);
  if not SetupComm(FIdentificador, 4096, 4096) then LancarErroES('SetupComm', GetLastError);
end;

procedure TPortaSerial.Abrir(const Porta: string);
var Path: UnicodeString;
begin
  Path := CaminhoDispositivo(Porta); { Validar antes de interferir em uma conexão existente. }
  Fechar;
  FNomePorta := Copy(string(Path), 5, MaxInt);
  FIdentificador := AbrirDispositivo(Path);
  if FIdentificador = INVALID_HANDLE_VALUE then LancarErroES('CreateFile', GetLastError);
  try
    ConfigurarDispositivo;
    DescartarEntrada;
  except
    Fechar;
    raise;
  end;
end;

procedure TPortaSerial.FecharDispositivo;
begin
  CloseHandle(FIdentificador);
end;

procedure TPortaSerial.Fechar;
begin
  if EstaAberta then begin
    FecharDispositivo;
    FIdentificador := INVALID_HANDLE_VALUE;
  end;
  LimparAnalisador;
end;

procedure TPortaSerial.DescartarDispositivo;
begin
  if not PurgeComm(FIdentificador, PURGE_RXABORT or PURGE_RXCLEAR) then LancarErroES('PurgeComm', GetLastError);
end;

procedure TPortaSerial.DescartarEntrada;
begin
  ExigirAberta;
  DescartarDispositivo;
  LimparAnalisador;
end;

function TPortaSerial.RelogioMs: QWord;
begin
  Result := GetTickCount64;
end;

procedure TPortaSerial.Pausar(Ms: DWORD);
begin
  Sleep(Ms);
end;

function TPortaSerial.PrazoFinal(PrazoMs: DWORD): QWord;
begin
  if (PrazoMs = 0) or (PrazoMs > 60000) then
    raise EErroSerial.Create('O prazo deve estar entre 1 e 60000 ms.');
  Result := RelogioMs + PrazoMs;
end;

function TPortaSerial.TempoRestante(InstanteFinal: QWord): DWORD;
var InstanteAtual: QWord;
begin
  InstanteAtual := RelogioMs;
  if InstanteAtual >= InstanteFinal then Result := 0 else Result := DWORD(InstanteFinal - InstanteAtual);
end;

procedure TPortaSerial.VerificarComunicacao;
var Erros: DWORD; Status: TComStat;
begin
  Erros := 0;
  Status := Default(TComStat);
  if not ClearCommError(FIdentificador, Erros, @Status) then LancarErroES('ClearCommError', GetLastError);
  if Erros <> 0 then LancarErroES('Erro de enquadramento, transbordamento ou interrupção na UART', ERROR_INVALID_DATA);
end;

function TPortaSerial.Transferir(Buffer: Pointer; Count, EsperaMs: DWORD; Writing: Boolean): DWORD;
var Overlap: TOverlapped; Completed: BOOL; Codigo, WaitResult, Transferidos: DWORD;
    Operacao: string;
begin
  Overlap := Default(TOverlapped);
  Overlap.hEvent := CreateEvent(nil, True, False, nil);
  if Overlap.hEvent = 0 then LancarErroES('CreateEvent', GetLastError);
  if Writing then Operacao := 'WriteFile' else Operacao := 'ReadFile';
  try
    Transferidos := 0;
    if Writing then Completed := Windows.WriteFile(FIdentificador, Buffer^, Count, Transferidos, @Overlap)
    else Completed := Windows.ReadFile(FIdentificador, Buffer^, Count, Transferidos, @Overlap);
    if not Completed then begin
      Codigo := GetLastError;
      if Codigo <> ERROR_IO_PENDING then LancarErroES(Operacao, Codigo);
      WaitResult := WaitForSingleObject(Overlap.hEvent, EsperaMs);
      if WaitResult <> WAIT_OBJECT_0 then begin
        if WaitResult = WAIT_TIMEOUT then Codigo := ERROR_TIMEOUT else Codigo := GetLastError;
        CancelIoEx(FIdentificador, @Overlap);
        { Concluir o cancelamento antes de reutilizar pilha, evento ou memória.
          Uma conclusão simultânea à expiração é válida e informa os bytes exatos. }
        Completed := GetOverlappedResult(FIdentificador, Overlap, Transferidos, True);
        if not Completed then begin
          if GetLastError <> ERROR_OPERATION_ABORTED then
            LancarErroES(Operacao + ' cancellation completion', GetLastError);
          if WaitResult <> WAIT_TIMEOUT then LancarErroES(Operacao + ' espera/cancel', Codigo);
          if Writing then begin
            Fechar;
            raise EPrazoSerialExpirado.Create('O prazo da escrita serial expirou; o resultado da transmissão é incerto. Reabra a porta.');
          end;
          Exit(0);
        end;
      end else if not GetOverlappedResult(FIdentificador, Overlap, Transferidos, False) then
        LancarErroES(Operacao + ' completion', GetLastError);
    end;
    Result := Transferidos;
  finally CloseHandle(Overlap.hEvent); end;
end;

function TPortaSerial.LerBloco(Buffer: Pointer; Count, EsperaMs: DWORD): DWORD;
var Status: TComStat; Erros, Solicitado: DWORD;
begin
  Status := Default(TComStat);
  Erros := 0;
  if not ClearCommError(FIdentificador, Erros, @Status) then LancarErroES('ClearCommError', GetLastError);
  if Erros <> 0 then LancarErroES('Erro de enquadramento, transbordamento ou interrupção na UART', ERROR_INVALID_DATA);
  Solicitado := Status.cbInQue;
  if Solicitado = 0 then Solicitado := 1;
  if Solicitado > Count then Solicitado := Count;
  Result := Transferir(Buffer, Solicitado, EsperaMs, False);
end;

function TPortaSerial.EscreverBloco(Buffer: Pointer; Count, EsperaMs: DWORD): DWORD;
begin
  VerificarComunicacao;
  Result := Transferir(Buffer, Count, EsperaMs, True);
end;

procedure TPortaSerial.EscreverComando(const Comando: RawByteString; InstanteFinal: QWord);
var Conteudo: RawByteString; I: Integer; Deslocamento, Escrito, EsperaMs: DWORD;
begin
  ExigirAberta;
  if Length(Comando) > SERIAL_MAX_COMANDO then raise EErroProtocoloSerial.Create('O comando excede 64 bytes.');
  for I := 1 to Length(Comando) do
    if not (Byte(Comando[I]) in [32..126]) then
      raise EErroProtocoloSerial.Create('Os comandos devem conter ASCII imprimível, sem CR ou LF.');
  Conteudo := Comando + #10;
  Deslocamento := 0;
  while Deslocamento < DWORD(Length(Conteudo)) do begin
    EsperaMs := TempoRestante(InstanteFinal);
    if EsperaMs = 0 then begin
      Fechar;
      raise EPrazoSerialExpirado.Create('Prazo da escrita serial excedido; reabra a porta antes de enviar outro comando.');
    end;
    Escrito := EscreverBloco(@Conteudo[Deslocamento + 1], Length(Conteudo) - Deslocamento, EsperaMs);
    if Escrito > DWORD(Length(Conteudo)) - Deslocamento then LancarErroES('Quantidade de bytes escritos inválida', ERROR_INVALID_DATA);
    if Escrito = 0 then begin
      Fechar;
      raise EPrazoSerialExpirado.Create('A escrita serial não avançou; reabra a porta antes de tentar novamente.');
    end;
    Inc(Deslocamento, Escrito);
  end;
end;

function TPortaSerial.LerAte(out Line: RawByteString; InstanteFinal: QWord): Boolean;
var Valor: Byte; EsperaMs, Recebido: DWORD; Invalido, MuitoLongo: Boolean; Candidato: RawByteString;
begin
  ExigirAberta;
  Line := '';
  while True do begin
    while FPosicao < FQuantidade do begin
      Valor := FMemoria[FPosicao];
      Inc(FPosicao);
      if Valor = 10 then begin
        Candidato := FLinha;
        Invalido := FASCIIInvalido;
        MuitoLongo := FDescartar;
        FLinha := '';
        FASCIIInvalido := False;
        FDescartar := False;
        if (Length(Candidato) > 0) and (Candidato[Length(Candidato)] = #13) then
          SetLength(Candidato, Length(Candidato) - 1);
        if MuitoLongo or (Length(Candidato) > SERIAL_MAX_RESPOSTA) then
          raise EErroProtocoloSerial.Create('A resposta excede 1024 bytes e foi descartada até LF.');
        if Invalido or (Pos(#13, Candidato) > 0) then
          raise EErroProtocoloSerial.Create('A resposta contém ASCII ou controles inválidos e foi descartada até LF.');
        Line := Candidato;
        Exit(True);
      end else if not FDescartar then begin
        if Length(FLinha) >= SERIAL_MAX_RESPOSTA + 1 then begin
          FLinha := '';
          FDescartar := True;
        end else begin
          if ((Valor < 32) and (Valor <> 13)) or (Valor > 126) then FASCIIInvalido := True;
          FLinha := FLinha + AnsiChar(Valor);
        end;
      end;
    end;
    EsperaMs := TempoRestante(InstanteFinal);
    if EsperaMs = 0 then Exit(False); { Conservar o quadro parcial limitado para uma leitura posterior. }
    if EsperaMs > 50 then EsperaMs := 50;
    Recebido := LerBloco(@FMemoria[0], SizeOf(FMemoria), EsperaMs);
    if Recebido > SizeOf(FMemoria) then LancarErroES('Quantidade de bytes lidos inválida', ERROR_INVALID_DATA);
    FPosicao := 0;
    FQuantidade := Recebido;
    if Recebido = 0 then Pausar(1); { Proteger contra drivers que retornam leituras vazias imediatamente. }
  end;
end;

procedure TPortaSerial.EnviarComando(const Comando: RawByteString; PrazoMs: DWORD);
begin
  EscreverComando(Comando, PrazoFinal(PrazoMs));
end;

function TPortaSerial.TentarLerLinha(out Line: RawByteString; PrazoMs: DWORD): Boolean;
begin
  Result := LerAte(Line, PrazoFinal(PrazoMs));
end;

function TPortaSerial.LerLinha(PrazoMs: DWORD): RawByteString;
begin
  if not TentarLerLinha(Result, PrazoMs) then raise EPrazoSerialExpirado.Create('O prazo da resposta serial expirou.');
end;

function TPortaSerial.TrocarMensagem(const Comando: RawByteString; PrazoMs: DWORD): RawByteString;
var InstanteFinal: QWord;
begin
  InstanteFinal := PrazoFinal(PrazoMs);
  EscreverComando(Comando, InstanteFinal);
  try
    if not LerAte(Result, InstanteFinal) then raise EPrazoSerialExpirado.Create('O prazo da troca serial expirou.');
  except
    { Uma resposta atrasada não pode ser confundida com a resposta do próximo comando. }
    Fechar;
    raise;
  end;
end;

end.
