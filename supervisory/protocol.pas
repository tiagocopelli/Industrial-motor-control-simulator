unit protocol;
{$mode objfpc}{$codepage utf8}{$H+}
interface
uses SysUtils, Classes, Math, serial_comm;
type
  EErroProtocolo = class(Exception);
  TTelemetriaFirmware = record
    Executando: Boolean;
    ReferenciaRPM, MedicaoRPM: Integer;
    CicloAtivoPct: Double;
  end;
  TSessaoProtocolo = class
  private
    FPorta: TPortaSerial;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Conectar(const NomePorta: string); virtual;
    procedure Desconectar; virtual;
    procedure Sincronizar; virtual;
    function Conectada: Boolean; virtual;
    function Solicitar(const Comando: RawByteString; PrazoMs: Cardinal): RawByteString; virtual;
    class procedure ConferirResposta(const Resposta, Expected: RawByteString); static;
    class function InterpretarTelemetria(const Resposta: RawByteString): TTelemetriaFirmware; static;
    class function InterpretarEstado(const Resposta: RawByteString): TTelemetriaFirmware; static;
    class function ComandoPID(Kp, Ki, Kd: Double): RawByteString; static;
  end;
function FormatoDecimal: TFormatSettings;
function Finito(Valor: Double): Boolean;
implementation
function FormatoDecimal: TFormatSettings;
begin
  Result := DefaultFormatSettings;
  Result.DecimalSeparator := '.';
  Result.ThousandSeparator := #0;
end;
function Finito(Valor: Double): Boolean;
begin Result := not IsNan(Valor) and not IsInfinite(Valor); end;
constructor TSessaoProtocolo.Create;
begin inherited Create; FPorta := TPortaSerial.Create; end;
destructor TSessaoProtocolo.Destroy;
begin FPorta.Free; inherited Destroy; end;
procedure TSessaoProtocolo.Conectar(const NomePorta: string);
begin FPorta.Abrir(NomePorta); end;
procedure TSessaoProtocolo.Desconectar;
begin FPorta.Fechar; end;
procedure TSessaoProtocolo.Sincronizar;
begin FPorta.DescartarEntrada; end;
function TSessaoProtocolo.Conectada: Boolean;
begin Result := FPorta.EstaAberta; end;
function TSessaoProtocolo.Solicitar(const Comando: RawByteString; PrazoMs: Cardinal): RawByteString;
begin Result := FPorta.TrocarMensagem(Comando, PrazoMs); end;
class procedure TSessaoProtocolo.ConferirResposta(const Resposta, Expected: RawByteString);
begin
  if Resposta <> Expected then raise EErroProtocolo.CreateFmt('Esperado "%s", recebido "%s".', [Expected, Resposta]);
end;
function CampoRPM(const Texto: string): Integer;
var I: Integer;
begin
  if Texto = '' then raise EErroProtocolo.Create('Campo de RPM vazio.');
  for I := 1 to Length(Texto) do
    if not (Texto[I] in ['0'..'9']) then raise EErroProtocolo.Create('Campo de RPM malformado.');
  if not TryStrToInt(Texto, Result) then raise EErroProtocolo.Create('Estouro de inteiro no RPM.');
  if (Result < 0) or (Result > 3000) then raise EErroProtocolo.Create('RPM fora da faixa de 0 a 3000.');
end;
class function TSessaoProtocolo.InterpretarTelemetria(const Resposta: RawByteString): TTelemetriaFirmware;
var Fields: TStringList; I, Dots: Integer; Texto: string;
begin
  if Copy(Resposta,1,Length('TELEMETRIA:')) <> 'TELEMETRIA:' then raise EErroProtocolo.Create('Era esperada uma resposta de telemetria.');
  Fields := TStringList.Create;
  try
    Fields.StrictDelimiter := True;
    Fields.Delimiter := ',';
    Fields.QuoteChar := #0;
    Fields.DelimitedText := string(Copy(Resposta,Length('TELEMETRIA:')+1,MaxInt));
    if Fields.Count <> 4 then raise EErroProtocolo.Create('A telemetria exige quatro campos.');
    if (Fields[0] <> 'EM_EXECUCAO') and (Fields[0] <> 'PARADO') then raise EErroProtocolo.Create('Estado do controlador inválido.');
    Result.Executando := Fields[0] = 'EM_EXECUCAO';
    Result.ReferenciaRPM := CampoRPM(Fields[1]);
    Result.MedicaoRPM := CampoRPM(Fields[2]);
    Texto := Fields[3];
    if Texto = '' then raise EErroProtocolo.Create('Campo de ciclo ativo vazio.');
    Dots := 0;
    for I := 1 to Length(Texto) do
      if Texto[I] = '.' then Inc(Dots)
      else if not (Texto[I] in ['0'..'9']) then raise EErroProtocolo.Create('Sintaxe de ciclo ativo inválida.');
    if (Dots > 1) or (Texto[1] = '.') or (Texto[Length(Texto)] = '.') then
      raise EErroProtocolo.Create('Decimal do ciclo ativo inválido.');
    if not TryStrToFloat(Texto, Result.CicloAtivoPct, FormatoDecimal) then raise EErroProtocolo.Create('Ciclo ativo inválido.');
    if not Finito(Result.CicloAtivoPct) then raise EErroProtocolo.Create('Ciclo ativo não finito.');
    if (Result.CicloAtivoPct < 0) or (Result.CicloAtivoPct > 100) then raise EErroProtocolo.Create('Ciclo ativo fora da faixa de 0 a 100.');
    if not Result.Executando and (Result.CicloAtivoPct <> 0) then raise EErroProtocolo.Create('O controlador parado apresenta saída diferente de zero.');
  finally Fields.Free; end;
end;
class function TSessaoProtocolo.ComandoPID(Kp, Ki, Kd: Double): RawByteString;
begin
  if not Finito(Kp) or not Finito(Ki) or not Finito(Kd) then raise EErroProtocolo.Create('Os ganhos PID devem ser finitos.');
  if (Kp < 0) or (Ki < 0) or (Kd < 0) or (Kp > 3.4e38) or (Ki > 3.4e38) or (Kd > 3.4e38) then
    raise EErroProtocolo.Create('Os ganhos PID devem ser não negativos e representáveis no formato float do firmware.');
  Result := 'DEFINIR_PID:' + FloatToStrF(Kp, ffGeneral, 9, 0, FormatoDecimal) + ',' +
    FloatToStrF(Ki, ffGeneral, 9, 0, FormatoDecimal) + ',' + FloatToStrF(Kd, ffGeneral, 9, 0, FormatoDecimal);
  if Length(Result) > SERIAL_MAX_COMANDO then raise EErroProtocolo.Create('O comando PID excede o limite do firmware.');
end;
class function TSessaoProtocolo.InterpretarEstado(const Resposta: RawByteString): TTelemetriaFirmware;
var P: Integer; Estado, RPM: string;
begin
  if Copy(Resposta, 1, 7) <> 'ESTADO:' then raise EErroProtocolo.Create('Era esperada uma resposta de estado.');
  P := Pos(',', Resposta);
  if P = 0 then raise EErroProtocolo.Create('Campos de estado ausentes.');
  Estado := string(Copy(Resposta, 8, P - 8)); RPM := string(Copy(Resposta, P + 1, MaxInt));
  if (Estado <> 'EM_EXECUCAO') and (Estado <> 'PARADO') then raise EErroProtocolo.Create('Estado informado inválido.');
  Result := Default(TTelemetriaFirmware);
  Result.Executando := Estado = 'EM_EXECUCAO'; Result.ReferenciaRPM := CampoRPM(RPM);
end;
end.
