program test_serial_comm;

{$mode objfpc}{$codepage utf8}{$H+}

uses Windows, SysUtils, serial_comm;

const ERROR_DEVICE_NOT_CONNECTED = 1167; { Constante ausente nas definições Windows do FPC 3.2.2. }

type
  TPortaSimulada = class(TPortaSerial)
  public
    Recebidos, Enviados: RawByteString;
    Device: UnicodeString;
    Configuracao: TDCB;
    LimiteLeitura, LimiteEscrita, CustoEscrita: DWORD;
    InstanteAtual: QWord;
    QuantidadeFechamentos: Integer;
    FalharAbertura, FalharConfiguracao, FalharLeitura, FalharEscrita, EscritaNula: Boolean;
    constructor Create;
  protected
    function AbrirDispositivo(const DeviceName: UnicodeString): THandle; override;
    procedure ConfigurarDispositivo; override;
    procedure FecharDispositivo; override;
    procedure DescartarDispositivo; override;
    function LerBloco(Buffer: Pointer; Count, EsperaMs: DWORD): DWORD; override;
    function EscreverBloco(Buffer: Pointer; Count, EsperaMs: DWORD): DWORD; override;
    function RelogioMs: QWord; override;
    procedure Pausar(Ms: DWORD); override;
  end;

var Verificacoes: Integer = 0;

constructor TPortaSimulada.Create;
begin
  inherited Create;
  LimiteLeitura := 3;
  LimiteEscrita := 2;
end;

function TPortaSimulada.AbrirDispositivo(const DeviceName: UnicodeString): THandle;
begin
  Device := DeviceName;
  if FalharAbertura then begin SetLastError(ERROR_ACCESS_DENIED); Exit(INVALID_HANDLE_VALUE); end;
  Result := 1;
end;

procedure TPortaSimulada.ConfigurarDispositivo;
begin
  if FalharConfiguracao then LancarErroES('simulado configuração', ERROR_GEN_FAILURE);
  Configuracao := Default(TDCB);
  AplicarConfiguracaoObrigatoria(Configuracao);
end;

procedure TPortaSimulada.FecharDispositivo;
begin
  Inc(QuantidadeFechamentos);
end;

procedure TPortaSimulada.DescartarDispositivo;
begin
  Recebidos := '';
end;

function TPortaSimulada.LerBloco(Buffer: Pointer; Count, EsperaMs: DWORD): DWORD;
begin
  if FalharLeitura then LancarErroES('simulado ler/disconnect', ERROR_DEVICE_NOT_CONNECTED);
  if Recebidos = '' then begin Inc(InstanteAtual, EsperaMs); Exit(0); end;
  Result := Length(Recebidos);
  if Result > Count then Result := Count;
  if Result > LimiteLeitura then Result := LimiteLeitura;
  Move(Recebidos[1], Buffer^, Result);
  Delete(Recebidos, 1, Result);
end;

function TPortaSimulada.EscreverBloco(Buffer: Pointer; Count, EsperaMs: DWORD): DWORD;
var Part: RawByteString;
begin
  Part := '';
  if FalharEscrita then LancarErroES('simulado escrever/disconnect', ERROR_DEVICE_NOT_CONNECTED);
  Inc(InstanteAtual, CustoEscrita);
  if EscritaNula then Exit(0);
  Result := Count;
  if Result > LimiteEscrita then Result := LimiteEscrita;
  SetLength(Part, Result);
  Move(Buffer^, Part[1], Result);
  Enviados := Enviados + Part;
  if EsperaMs = 0 then raise Exception.Create('simulado recebido um zero espera prazo.');
end;

function TPortaSimulada.RelogioMs: QWord;
begin
  Result := InstanteAtual;
end;

procedure TPortaSimulada.Pausar(Ms: DWORD);
begin
  Inc(InstanteAtual, Ms);
end;

procedure Exigir(Valor: Boolean; const Description: string);
begin
  Inc(Verificacoes);
  if not Valor then raise Exception.Create('FALHOU: ' + Description);
end;

procedure ExecutarTestesLocais;
const BadNames: array[0..7] of string = ('', 'COM0', 'COM65536', 'COM1x', 'COM-1', 'COM:', '\\.\COM11', 'file.txt');
var Porta: TPortaSimulada; I: Integer; LancouErro: Boolean; Line, Previous: RawByteString;
    Inicio: QWord;
begin
  Exigir(TPortaSerial.CaminhoDispositivo('COM1') = '\\.\COM1', 'COM1 path');
  Exigir(TPortaSerial.CaminhoDispositivo('COM11') = '\\.\COM11', 'COM11 path');
  Exigir(TPortaSerial.CaminhoDispositivo(' com256 ') = '\\.\COM256', 'high COM e normalized case');
  for I := 0 to High(BadNames) do begin
    LancouErro := False;
    try TPortaSerial.CaminhoDispositivo(BadNames[I]); except on E: EErroSerial do LancouErro := True; end;
    Exigir(LancouErro, 'inválido device name rejeitado');
  end;
  Porta := TPortaSimulada.Create;
  try
    LancouErro := False;
    try Porta.EnviarComando('TESTAR'); except on E: EErroSerial do LancouErro := True; end;
    Exigir(LancouErro, 'send antes aberta rejeitado');
    Porta.Abrir('COM11');
    Exigir(Porta.EstaAberta and (Porta.NomePorta = 'COM11'), 'aberta estado');
    Exigir(Porta.Device = '\\.\COM11', 'CreateFile device path');
    Exigir(Porta.Configuracao.DCBlength = SizeOf(TDCB), 'DCB tamanho');
    Exigir(Porta.Configuracao.BaudRate = 115200, '115200 baud');
    Exigir(Porta.Configuracao.ByteSize = 8, '8 dados bits');
    Exigir(Porta.Configuracao.Parity = NOPARITY, 'nenhum parity');
    Exigir(Porta.Configuracao.StopBits = ONESTOPBIT, 'one stop bit');
    Exigir(Porta.Configuracao.flags = bm_DCB_fBinary, 'DTR/RTS e every flow-control sinalizador desabilitado');
    Porta.EnviarComando('TESTAR');
    Exigir(Porta.Enviados = 'TESTAR'#10, 'parcial escritas produce exatamente one LF-framed comando');
    Porta.Enviados := '';
    Porta.EnviarComando(StringOfChar('x', 64));
    Exigir(Length(Porta.Enviados) = 65, 'máximo comando comprimento');
    Previous := Porta.Enviados;
    LancouErro := False;
    try Porta.EnviarComando(StringOfChar('x', 65)); except on E: EErroProtocoloSerial do LancouErro := True; end;
    Exigir(LancouErro and (Porta.Enviados = Previous), 'longo comando rejeitado antes escrita');
    for I in [0, 9, 10, 13, 127, 255] do begin
      LancouErro := False;
      try Porta.EnviarComando('TESTAR' + AnsiChar(I)); except on E: EErroProtocoloSerial do LancouErro := True; end;
      Exigir(LancouErro and (Porta.Enviados = Previous), 'inválido outgoing ASCII rejeitado sem escrita');
    end;
    Porta.Enviados := '';
    Porta.EnviarComando('');
    Exigir(Porta.Enviados = #10, 'vazia comando permanece um válido transporte frame');
    Porta.Recebidos := 'PRONTO'#13#10'VERSAO:0.5.0'#10;
    Exigir(Porta.LerLinha = 'PRONTO', 'fragmentado CRLF');
    Exigir(Porta.LerLinha = 'VERSAO:0.5.0', 'próximo LF resposta preservado');
    Porta.LimiteLeitura := 256;
    Porta.Recebidos := 'A'#10'B'#10;
    Exigir(Porta.LerLinha = 'A', 'primeiro batched line');
    Exigir(Porta.LerLinha = 'B', 'segundo batched line');
    Porta.Recebidos := 'PART';
    Exigir(not Porta.TentarLerLinha(Line, 10), 'parcial frame expiracao');
    Exigir((Line = '') and Porta.EstaAberta, 'ler expiracao preserva conexão');
    Porta.Recebidos := 'IAL'#13#10;
    Exigir(Porta.LerLinha = 'PARTIAL', 'parcial frame survives expiracao');
    Porta.Recebidos := StringOfChar('x', 1024) + #13#10;
    Exigir(Length(Porta.LerLinha) = 1024, 'máximo CRLF resposta');
    Porta.Recebidos := StringOfChar('x', 1025) + #10'PRONTO'#10;
    LancouErro := False;
    try Porta.LerLinha; except on E: EErroProtocoloSerial do LancouErro := True; end;
    Exigir(LancouErro, 'overlong frame rejeitado');
    Exigir(Porta.LerLinha = 'PRONTO', 'recovery depois overlong frame');
    Porta.Recebidos := StringOfChar('x', 1500);
    Exigir(not Porta.TentarLerLinha(Line, 10), 'oversized incomplete frame stays limitado até expiracao');
    Porta.Recebidos := 'ignored'#10'PRONTO'#10;
    LancouErro := False;
    try Porta.LerLinha; except on E: EErroProtocoloSerial do LancouErro := True; end;
    Exigir(LancouErro, 'descartar estado persists until LF');
    Exigir(Porta.LerLinha = 'PRONTO', 'recovery depois oversized parcial frame');
    for I in [0, 9, 13, 127, 255] do begin
      Porta.Recebidos := 'BAD' + AnsiChar(I) + 'X'#10'PRONTO'#10;
      LancouErro := False;
      try Porta.LerLinha; except on E: EErroProtocoloSerial do LancouErro := True; end;
      Exigir(LancouErro, 'inválido resposta byte rejeitado até LF');
      Exigir(Porta.LerLinha = 'PRONTO', 'válido próximo frame preservado');
    end;
    Porta.Recebidos := 'PARTIAL';
    Exigir(not Porta.TentarLerLinha(Line, 10), 'parcial dados antes purge');
    Porta.DescartarEntrada;
    Porta.Recebidos := 'NEW'#10;
    Exigir(Porta.LerLinha = 'NEW', 'purge limpa parcial frame');
    Porta.Recebidos := #10;
    Exigir(Porta.LerLinha = '', 'vazia resposta line');
    Porta.Recebidos := 'PRONTO'#10;
    Exigir(Porta.TrocarMensagem('TESTAR') = 'PRONTO', 'single-line exchange');
    LancouErro := False;
    try Porta.TrocarMensagem('TESTAR', 10); except on E: EPrazoSerialExpirado do LancouErro := True; end;
    Exigir(LancouErro and not Porta.EstaAberta, 'exchange expiracao closes para rejeitar antigo respostas');
    Porta.Abrir('COM11');
    Porta.Recebidos := 'BAD'#0#10;
    LancouErro := False;
    try Porta.TrocarMensagem('TESTAR'); except on E: EErroProtocoloSerial do LancouErro := True; end;
    Exigir(LancouErro and not Porta.EstaAberta, 'exchange parse falha closes para avoid misattribution');
    Porta.Abrir('COM11');
    Porta.FalharLeitura := True;
    LancouErro := False;
    try Porta.LerLinha; except on E: EErroESerial do LancouErro := E.ErroWindows = ERROR_DEVICE_NOT_CONNECTED; end;
    Exigir(LancouErro and not Porta.EstaAberta, 'ler disconnect closes e preserva Windows erro');
    Porta.FalharLeitura := False;
    Porta.Abrir('COM11');
    Porta.FalharEscrita := True;
    LancouErro := False;
    try Porta.EnviarComando('TESTAR'); except on E: EErroESerial do LancouErro := True; end;
    Exigir(LancouErro and not Porta.EstaAberta, 'escrever disconnect closes');
    Porta.FalharEscrita := False;
    Porta.Abrir('COM11');
    Porta.EscritaNula := True;
    LancouErro := False;
    try Porta.EnviarComando('TESTAR'); except on E: EPrazoSerialExpirado do LancouErro := True; end;
    Exigir(LancouErro and not Porta.EstaAberta, 'sem-progresso escrever closes');
    Porta.EscritaNula := False;
    Porta.Abrir('COM11');
    Porta.CustoEscrita := 6;
    LancouErro := False;
    try Porta.EnviarComando('AJUDA', 10); except on E: EPrazoSerialExpirado do LancouErro := True; end;
    Exigir(LancouErro and not Porta.EstaAberta, 'parcial escrever obedece acumulado prazo');
    Porta.Abrir('COM11');
    Porta.CustoEscrita := 4;
    Inicio := Porta.InstanteAtual;
    LancouErro := False;
    try Porta.TrocarMensagem('TESTAR', 20); except on E: EPrazoSerialExpirado do LancouErro := True; end;
    Exigir(LancouErro and not Porta.EstaAberta, 'exchange compartilha one escrever/ler prazo');
    Exigir(Porta.InstanteAtual - Inicio <= 21, 'ler faz não receber um recente expiracao prazo');
    Porta.CustoEscrita := 0;
    Porta.FalharConfiguracao := True;
    LancouErro := False;
    try Porta.Abrir('COM11'); except on E: EErroESerial do LancouErro := True; end;
    Exigir(LancouErro and not Porta.EstaAberta, 'configuração falha liberação');
    Porta.FalharConfiguracao := False;
    Porta.FalharAbertura := True;
    LancouErro := False;
    try Porta.Abrir('COM11'); except on E: EErroESerial do LancouErro := E.ErroWindows = ERROR_ACCESS_DENIED; end;
    Exigir(LancouErro and not Porta.EstaAberta, 'ocupada/access-denied falha');
    Porta.FalharAbertura := False;
    Porta.Abrir('COM11');
    LancouErro := False;
    try Porta.EnviarComando('TESTAR', 0); except on E: EErroSerial do LancouErro := True; end;
    Exigir(LancouErro and Porta.EstaAberta, 'zero expiracao rejeitado sem alterar aberta conexão');
    LancouErro := False;
    try Porta.LerLinha(60001); except on E: EErroSerial do LancouErro := True; end;
    Exigir(LancouErro and Porta.EstaAberta, 'expiracao superior bound');
    LancouErro := False;
    try Porta.Abrir('invalid'); except on E: EErroSerial do LancouErro := True; end;
    Exigir(LancouErro and Porta.EstaAberta, 'inválido reabrir leaves existente port alone');
    Porta.Fechar;
    I := Porta.QuantidadeFechamentos;
    Porta.Fechar;
    Exigir(Porta.QuantidadeFechamentos = I, 'fechar é idempotente');
  finally Porta.Free; end;
end;

procedure ExecutarNoHardware(const Nome: string);
var Porta: TPortaSerial; Resposta: RawByteString;
begin
  Porta := TPortaSerial.Create;
  try
    Porta.Abrir(Nome);
    Sleep(2000); { Algumas pontes USB reiniciam ao abrir; descartar a saída inicial da ROM. }
    Porta.DescartarEntrada;
    Resposta := Porta.TrocarMensagem('TESTAR');
    Exigir(Resposta = 'PRONTO', 'hardware TESTAR');
    WriteLn('TESTAR -> ', Resposta);
    Resposta := Porta.TrocarMensagem('VERSAO');
    Exigir(Resposta = 'VERSAO:0.5.0', 'hardware firmware versão');
    WriteLn('VERSAO -> ', Resposta);
    Resposta := Porta.TrocarMensagem('CRC16:123456789');
    Exigir(Resposta = 'CRC16:4B37', 'hardware CRC');
    WriteLn('CRC16 -> ', Resposta);
  finally Porta.Free; end;
end;

begin
  try
    if (ParamCount <> 0) and ((ParamCount <> 2) or (ParamStr(1) <> '--porta')) then
      raise Exception.Create('Uso: test_serial_comm.exe [--porta COM11]');
    ExecutarTestesLocais;
    WriteLn('Todas as ', Verificacoes, ' verificações seriais determinísticas aprovadas (transporte simulado).');
    if ParamCount = 2 then begin
      ExecutarNoHardware(ParamStr(2));
      WriteLn('Todas as 3 verificações seriais físicas aprovadas.');
    end;
  except on E: Exception do begin
    WriteLn(StdErr, E.ClassName, ': ', E.Message);
    ExitCode := 1;
  end; end;
end.
