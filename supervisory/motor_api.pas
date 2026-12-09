unit motor_api;

{$mode objfpc}{$codepage utf8}{$H+}
{$PACKRECORDS C}
{$IFNDEF WIN64}{$FATAL This unit requires Windows x86_64}{$ENDIF}
{$IFNDEF CPUX86_64}{$FATAL This unit requires Windows x86_64}{$ENDIF}

interface

uses SysUtils, Windows, Math;

const
  MOTOR_OK = 0;
  MOTOR_NAO_INICIALIZADO = 1;
  MOTOR_ARGUMENTO_INVALIDO = 2;
  MOTOR_ERRO_NUMERICO = 3;
  MOTOR_MEMORIA_INSUFICIENTE = 4;
  MOTOR_LIMITE_PASSOS = 5;
  MOTOR_PERIODO = 0.020;

type
  EErroBibliotecaMotor = class(Exception);
  TParametrosMotor = record
    TensaoNominal, Resistencia, Indutancia, Inercia: Double;
    AtritoViscoso, ConstanteTorque, ConstanteFCEM, TorqueCarga: Double;
  end;
  PParametrosMotor = ^TParametrosMotor;
  TInicializarMotor = function(Parameters: PParametrosMotor): LongInt; cdecl;
  TReiniciarMotor = function: LongInt; cdecl;
  TAvancarMotor = function(DutyCyclePct, IntervalS: Double): LongInt; cdecl;
  TLerMotor = function(Valor: PDouble): LongInt; cdecl;
  TDefinirCargaMotor = function(LoadTorqueNm: Double): LongInt; cdecl;
  TVersaoMotor = function(Buffer: PAnsiChar; Capacity: SizeUInt): LongInt; cdecl;

  { A DLL Fortran possui uma única instância. Serializar os acessos; objetos
    invólucros diferentes não criam motores independentes no mesmo módulo DLL. }
  TBibliotecaMotor = class
  private
    FIdentificador: HMODULE;
    FInicializado: Boolean;
    FCaminho: string;
    FQuantidadeSimbolos: Integer;
    FInicializar: TInicializarMotor;
    FReiniciar: TReiniciarMotor;
    FAvancar: TAvancarMotor;
    FRPM, FCorrente, FTorque: TLerMotor;
    FDefinirCarga: TDefinirCargaMotor;
    FVersao: TVersaoMotor;
    function Resolver(const Nome: AnsiString): Pointer;
    function IniciarChamada(NeedMotor: Boolean): TFPUExceptionMask;
    procedure ConcluirChamada(const SavedMask: TFPUExceptionMask);
    function ObterCarregada: Boolean;
  public
    destructor Destroy; override;
    class function CaminhoAplicacao(const Nome: string): string; static;
    class function ParametrosPadrao: TParametrosMotor; static;
    procedure Carregar(const Nome: string = 'motor_simulator.dll');
    procedure Descarregar;
    function Inicializar(Parameters: PParametrosMotor = nil): LongInt;
    function Reiniciar: LongInt;
    function Avancar(DutyCyclePct: Double; IntervalS: Double = MOTOR_PERIODO): LongInt;
    function LerRPM(var Valor: Double): LongInt;
    function LerCorrente(var Valor: Double): LongInt;
    function LerTorque(var Valor: Double): LongInt;
    function DefinirCarga(LoadTorqueNm: Double): LongInt;
    function Versao: string;
    property Carregada: Boolean read ObterCarregada;
    property Inicializada: Boolean read FInicializado;
    property CaminhoBiblioteca: string read FCaminho;
    property QuantidadeSimbolos: Integer read FQuantidadeSimbolos;
  end;

implementation

{$if SizeOf(Pointer) <> 8}{$fatal Pointer must be 64-bit}{$endif}
{$if SizeOf(Double) <> 8}{$fatal Double must be 64-bit}{$endif}
{$if SizeOf(LongInt) <> 4}{$fatal C int must be 32-bit}{$endif}
{$if SizeOf(SizeUInt) <> 8}{$fatal size_t must be 64-bit}{$endif}
{$if SizeOf(TParametrosMotor) <> 64}{$fatal Parameter record must be 64 bytes}{$endif}

class function TBibliotecaMotor.CaminhoAplicacao(const Nome: string): string;
begin
  if Nome = '' then
    raise EErroBibliotecaMotor.Create('O caminho relativo à aplicação não pode estar vazio.');
  if ((Length(Nome) >= 3) and (Nome[2] = ':') and (Nome[3] in ['\', '/'])) or
     (Copy(Nome, 1, 2) = '\\') then
    Result := ExpandFileName(Nome)
  else begin
    if (ExtractFileDrive(Nome) <> '') or (Nome[1] in ['\', '/']) then
      raise EErroBibliotecaMotor.Create('Use um caminho absoluto completo ou relativo à aplicação.');
    Result := ExpandFileName(ExtractFilePath(ParamStr(0)) + Nome);
  end;
end;

class function TBibliotecaMotor.ParametrosPadrao: TParametrosMotor;
begin
  Result.TensaoNominal := 24;
  Result.Resistencia := 2;
  Result.Indutancia := 0.01;
  Result.Inercia := 0.001;
  Result.AtritoViscoso := 0.0001;
  Result.ConstanteTorque := 0.07;
  Result.ConstanteFCEM := 0.07;
  Result.TorqueCarga := 0;
end;

function TBibliotecaMotor.ObterCarregada: Boolean;
begin
  Result := FIdentificador <> 0;
end;

function TBibliotecaMotor.Resolver(const Nome: AnsiString): Pointer;
begin
  Result := Pointer(GetProcAddress(FIdentificador, PAnsiChar(Nome)));
  if Result = nil then
    raise EErroBibliotecaMotor.CreateFmt('O símbolo obrigatório %s está ausente em %s.', [Nome, FCaminho]);
  Inc(FQuantidadeSimbolos);
end;

procedure TBibliotecaMotor.Carregar(const Nome: string);
var
  WidePath: UnicodeString;
  ErrorCode: DWORD;
begin
  Descarregar;
  FCaminho := CaminhoAplicacao(Nome);
  if not FileExists(FCaminho) then
    raise EErroBibliotecaMotor.CreateFmt('A DLL do motor não existe: %s', [FCaminho]);
  WidePath := UnicodeString(FCaminho);
  { Não procurar dependências no diretório atual nem no PATH. A pasta confiável
    de distribuição e System32 compõem todo o conjunto de pesquisa. }
  FIdentificador := LoadLibraryExW(PWideChar(WidePath), 0,
    LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR or LOAD_LIBRARY_SEARCH_SYSTEM32);
  if FIdentificador = 0 then begin
    ErrorCode := GetLastError;
    raise EErroBibliotecaMotor.CreateFmt(
      'Não foi possível carregar %s (erro Windows %d: %s). Verifique a arquitetura Win64 e as dependências na mesma pasta.',
      [FCaminho, ErrorCode, SysErrorMessage(ErrorCode)]);
  end;
  try
    Pointer(FInicializar) := Resolver('motor_inicializar');
    Pointer(FReiniciar) := Resolver('motor_reiniciar');
    Pointer(FAvancar) := Resolver('motor_avancar');
    Pointer(FRPM) := Resolver('motor_ler_rpm');
    Pointer(FCorrente) := Resolver('motor_ler_corrente');
    Pointer(FTorque) := Resolver('motor_ler_torque');
    Pointer(FDefinirCarga) := Resolver('motor_definir_carga');
    Pointer(FVersao) := Resolver('motor_ler_versao');
  except
    Descarregar;
    raise;
  end;
end;

procedure TBibliotecaMotor.Descarregar;
begin
  FInicializado := False;
  FQuantidadeSimbolos := 0;
  FInicializar := nil;
  FReiniciar := nil;
  FAvancar := nil;
  FRPM := nil;
  FCorrente := nil;
  FTorque := nil;
  FDefinirCarga := nil;
  FVersao := nil;
  if FIdentificador <> 0 then begin
    FreeLibrary(FIdentificador);
    FIdentificador := 0;
  end;
end;

destructor TBibliotecaMotor.Destroy;
begin
  Descarregar;
  inherited Destroy;
end;

function TBibliotecaMotor.IniciarChamada(NeedMotor: Boolean): TFPUExceptionMask;
begin
  if not Carregada then raise EErroBibliotecaMotor.Create('Carregue a DLL do motor antes de chamar sua API.');
  if NeedMotor and not FInicializado then
    raise EErroBibliotecaMotor.Create('Inicialize o motor virtual antes de utilizá-lo.');
  { Fortran valida valores IEEE e retorna erros. As exceções de ponto flutuante
    padrão do Pascal não devem encerrar uma chamada externa antes dessa validação. }
  Result := SetExceptionMask([exInvalidOp, exDenormalized, exZeroDivide,
                             exOverflow, exUnderflow, exPrecision]);
end;

procedure TBibliotecaMotor.ConcluirChamada(const SavedMask: TFPUExceptionMask);
begin
  ClearExceptions(False);
  SetExceptionMask(SavedMask);
end;

function TBibliotecaMotor.Inicializar(Parameters: PParametrosMotor): LongInt;
var Saved: TFPUExceptionMask;
begin
  Saved := IniciarChamada(False);
  try
    Result := FInicializar(Parameters);
    if Result = MOTOR_OK then FInicializado := True;
  finally ConcluirChamada(Saved); end;
end;

function TBibliotecaMotor.Reiniciar: LongInt;
var Saved: TFPUExceptionMask;
begin
  Saved := IniciarChamada(True);
  try Result := FReiniciar(); finally ConcluirChamada(Saved); end;
end;

function TBibliotecaMotor.Avancar(DutyCyclePct, IntervalS: Double): LongInt;
var Saved: TFPUExceptionMask;
begin
  Saved := IniciarChamada(True);
  try Result := FAvancar(DutyCyclePct, IntervalS); finally ConcluirChamada(Saved); end;
end;

function TBibliotecaMotor.LerRPM(var Valor: Double): LongInt;
var Saved: TFPUExceptionMask;
begin
  Saved := IniciarChamada(True);
  try Result := FRPM(@Valor); finally ConcluirChamada(Saved); end;
end;

function TBibliotecaMotor.LerCorrente(var Valor: Double): LongInt;
var Saved: TFPUExceptionMask;
begin
  Saved := IniciarChamada(True);
  try Result := FCorrente(@Valor); finally ConcluirChamada(Saved); end;
end;

function TBibliotecaMotor.LerTorque(var Valor: Double): LongInt;
var Saved: TFPUExceptionMask;
begin
  Saved := IniciarChamada(True);
  try Result := FTorque(@Valor); finally ConcluirChamada(Saved); end;
end;

function TBibliotecaMotor.DefinirCarga(LoadTorqueNm: Double): LongInt;
var Saved: TFPUExceptionMask;
begin
  Saved := IniciarChamada(True);
  try Result := FDefinirCarga(LoadTorqueNm); finally ConcluirChamada(Saved); end;
end;

function TBibliotecaMotor.Versao: string;
type TMemoriaVersao = array[0..63] of AnsiChar;
var Saved: TFPUExceptionMask; Buffer: TMemoriaVersao; Codigo: LongInt;
begin
  Saved := IniciarChamada(False);
  try
    Buffer := Default(TMemoriaVersao);
    Codigo := FVersao(@Buffer[0], SizeOf(Buffer));
    if Codigo <> MOTOR_OK then raise EErroBibliotecaMotor.CreateFmt('motor_ler_versao falhou: %d', [Codigo]);
    if Buffer[High(Buffer)] <> #0 then raise EErroBibliotecaMotor.Create('A versão da DLL não possui terminador.');
    Result := string(PAnsiChar(@Buffer[0]));
  finally ConcluirChamada(Saved); end;
end;

end.
