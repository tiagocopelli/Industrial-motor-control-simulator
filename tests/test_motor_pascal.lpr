program test_motor_pascal;

{$mode objfpc}{$codepage utf8}{$H+}

uses SysUtils, Math, Windows, motor_api;

var
  Verificacoes: Integer = 0;
  Motor: TBibliotecaMotor;

procedure Exigir(Condicao: Boolean; const TextoMensagem: string);
begin
  Inc(Verificacoes);
  if not Condicao then raise Exception.Create('FALHOU: ' + TextoMensagem);
end;

procedure CloseTo(Actual, Expected, Tolerance: Double; const TextoMensagem: string);
begin
  Exigir(not IsNan(Actual) and not IsInfinite(Actual), TextoMensagem + ' é finito');
  Exigir(Abs(Actual - Expected) <= Tolerance, TextoMensagem);
end;

function RPM: Double;
begin
  Result := 123;
  Exigir(Motor.LerRPM(Result) = MOTOR_OK, 'ler RPM');
end;

function Corrente: Double;
begin
  Result := 123;
  Exigir(Motor.LerCorrente(Result) = MOTOR_OK, 'ler corrente');
end;

function Torque: Double;
begin
  Result := 123;
  Exigir(Motor.LerTorque(Result) = MOTOR_OK, 'ler torque');
end;

procedure Simulate(CicloAtivo: Double; Steps: Integer = 500);
var I: Integer;
begin
  for I := 1 to Steps do Exigir(Motor.Avancar(CicloAtivo, 0.020) = MOTOR_OK, '20 ms integration');
end;

procedure TestLoading;
var LancouErro: Boolean; Valor: Double; SystemPath: array[0..32767] of WideChar; Count: UINT;
    Parameters: TParametrosMotor;
begin
  LancouErro := False;
  try Motor.Avancar(50); except on E: EErroBibliotecaMotor do LancouErro := True; end;
  Exigir(LancouErro, 'rejeitar chamadas antes DLL carga');
  LancouErro := False;
  try Motor.Carregar('this_motor_library_does_not_exist.dll');
  except on E: EErroBibliotecaMotor do LancouErro := Pos('não existe', E.Message) > 0; end;
  Exigir(LancouErro and not Motor.Carregada, 'ausente DLL erro');
  Count := GetSystemDirectoryW(@SystemPath[0], Length(SystemPath));
  Exigir((Count > 0) and (Count < Length(SystemPath)), 'system directory lookup');
  LancouErro := False;
  try Motor.Carregar(string(UnicodeString(PWideChar(@SystemPath[0]))) + '\kernel32.dll');
  except on E: EErroBibliotecaMotor do LancouErro := Pos('motor_inicializar', E.Message) > 0; end;
  Exigir(LancouErro and not Motor.Carregada and (Motor.QuantidadeSimbolos = 0), 'ausente symbol liberação');
  Motor.Carregar;
  Exigir(Motor.Carregada and (Motor.QuantidadeSimbolos = 8), 'resolve todos eight symbols');
  Exigir(Motor.CaminhoBiblioteca = TBibliotecaMotor.CaminhoAplicacao('motor_simulator.dll'), 'absolute application path');
  Exigir(Motor.Versao = '0.2.0', 'versão antes motor inicialização');
  LancouErro := False;
  Valor := 123;
  try Motor.LerRPM(Valor); except on E: EErroBibliotecaMotor do LancouErro := True; end;
  Exigir(LancouErro and (Valor = 123), 'rejeitar measurements antes inicialização');
  Exigir(Motor.Inicializar() = MOTOR_OK, 'inicializar defaults');
  Exigir(Motor.Inicializada, 'inicializado sinalizador');
  Exigir(SizeOf(TParametrosMotor) = 64, 'C record tamanho');
  Parameters := TBibliotecaMotor.ParametrosPadrao;
  Exigir(PtrUInt(@Parameters.TensaoNominal) - PtrUInt(@Parameters) = 0, 'voltage ABI offset');
  Exigir(PtrUInt(@Parameters.Resistencia) - PtrUInt(@Parameters) = 8, 'resistencia ABI offset');
  Exigir(PtrUInt(@Parameters.Indutancia) - PtrUInt(@Parameters) = 16, 'indutancia ABI offset');
  Exigir(PtrUInt(@Parameters.Inercia) - PtrUInt(@Parameters) = 24, 'inercia ABI offset');
  Exigir(PtrUInt(@Parameters.AtritoViscoso) - PtrUInt(@Parameters) = 32, 'friction ABI offset');
  Exigir(PtrUInt(@Parameters.ConstanteTorque) - PtrUInt(@Parameters) = 40, 'torque constant ABI offset');
  Exigir(PtrUInt(@Parameters.ConstanteFCEM) - PtrUInt(@Parameters) = 48, 'EMF constant ABI offset');
  Exigir(PtrUInt(@Parameters.TorqueCarga) - PtrUInt(@Parameters) = 56, 'carga ABI offset');
  CloseTo(RPM, 0, 0, 'inicial RPM');
  CloseTo(Corrente, 0, 0, 'inicial corrente');
  CloseTo(Torque, 0, 0, 'inicial torque');
end;

procedure TestPhysics;
var CicloAtivo: Integer; W, ExpectedI, Baseline, LoadedSpeed: Double;
begin
  Exigir(Motor.Avancar(50) = MOTOR_OK, 'inicial transient integration');
  CloseTo(RPM, 59.777046685448489, 1e-9, 'Fortran referencia RPM em 20ms e 50 percent');
  CloseTo(Corrente, 5.7364922706067523, 1e-12, 'Fortran referencia corrente em 20ms');
  for CicloAtivo in [0, 50, 100] do begin
    Exigir(Motor.Reiniciar = MOTOR_OK, 'reiniciar antes duty teste');
    Simulate(CicloAtivo);
    W := (0.07 * 24 * CicloAtivo / 100) / (2 * 0.0001 + 0.07 * 0.07);
    ExpectedI := (24 * CicloAtivo / 100 - 0.07 * W) / 2;
    CloseTo(RPM, W * 60 / (2 * Pi), 1e-6, 'Fortran analítico regime RPM');
    CloseTo(Corrente, ExpectedI, 1e-8, 'Fortran analítico regime corrente');
    CloseTo(Torque, 0.07 * Corrente, 1e-12, 'electromagnetic torque equation');
  end;
  Exigir(RPM > 3000, 'nenhum artificial velocidade clipping');
  Baseline := RPM;
  Exigir(Motor.DefinirCarga(0.2) = MOTOR_OK, 'set carga');
  Simulate(100);
  LoadedSpeed := RPM;
  Exigir(LoadedSpeed < Baseline, 'carga reduces velocidade');
  W := (0.07 * 24 - 2 * 0.2) / (2 * 0.0001 + 0.07 * 0.07);
  CloseTo(LoadedSpeed, W * 60 / (2 * Pi), 1e-6, 'loaded regime referencia');
  Exigir(Motor.Reiniciar = MOTOR_OK, 'reiniciar estado e inicial carga');
  CloseTo(RPM, 0, 0, 'reiniciar RPM');
  CloseTo(Corrente, 0, 0, 'reiniciar corrente');
  Exigir(Motor.DefinirCarga(-0.2) = MOTOR_OK, 'sinalizado externo torque');
  Simulate(0, 100);
  Exigir((RPM > 0) and (Corrente < 0), 'externally driven regeneration');
end;

procedure TestInvalid;
var I, Field: Integer; Bad: array[0..4] of Double; Before, Valor: Double;
    Parameters: TParametrosMotor;
    SavedMask: TFPUExceptionMask;
begin
  Exigir(Motor.Inicializar() = MOTOR_OK, 'reinitialize antes inválido inputs');
  Simulate(50, 5);
  Before := RPM;
  Bad[0] := -1; Bad[1] := 101; Bad[2] := NaN; Bad[3] := Infinity; Bad[4] := NegInfinity;
  for I := 0 to High(Bad) do begin
    Exigir(Motor.Avancar(Bad[I]) = MOTOR_ARGUMENTO_INVALIDO, 'inválido duty');
    CloseTo(RPM, Before, 0, 'inválido duty preserva estado');
  end;
  for I := 2 to High(Bad) do begin
    Exigir(Motor.DefinirCarga(Bad[I]) = MOTOR_ARGUMENTO_INVALIDO, 'não-finito carga');
    Exigir(Motor.Avancar(50, Bad[I]) = MOTOR_ARGUMENTO_INVALIDO, 'não-finito interval');
  end;
  Exigir(Motor.Avancar(50, 0) = MOTOR_ARGUMENTO_INVALIDO, 'zero período');
  Exigir(Motor.Avancar(50, -1) = MOTOR_ARGUMENTO_INVALIDO, 'negative período');
  Exigir(Motor.Avancar(50, 1.1) = MOTOR_ARGUMENTO_INVALIDO, 'período superior bound');
  for Field := 0 to 7 do begin
    for I := 2 to High(Bad) do begin
      Parameters := TBibliotecaMotor.ParametrosPadrao;
      case Field of
        0: Parameters.TensaoNominal := Bad[I];
        1: Parameters.Resistencia := Bad[I];
        2: Parameters.Indutancia := Bad[I];
        3: Parameters.Inercia := Bad[I];
        4: Parameters.AtritoViscoso := Bad[I];
        5: Parameters.ConstanteTorque := Bad[I];
        6: Parameters.ConstanteFCEM := Bad[I];
        7: Parameters.TorqueCarga := Bad[I];
      end;
      Exigir(Motor.Inicializar(@Parameters) = MOTOR_ARGUMENTO_INVALIDO, 'não-finito parameter campo');
      CloseTo(RPM, Before, 0, 'inválido inicialização preserva estado');
    end;
  end;
  Parameters := TBibliotecaMotor.ParametrosPadrao;
  Parameters.Indutancia := 0;
  Exigir(Motor.Inicializar(@Parameters) = MOTOR_ARGUMENTO_INVALIDO, 'zero indutancia');
  Parameters.Indutancia := 1e-8;
  Exigir(Motor.Inicializar(@Parameters) = MOTOR_OK, 'inicializar rígido modelo');
  Exigir(Motor.Avancar(100) = MOTOR_ERRO_NUMERICO, 'rígido integration rejeitado');
  CloseTo(RPM, 0, 0, 'falhou rígido passo preserva estado');
  Parameters := TBibliotecaMotor.ParametrosPadrao;
  Parameters.TensaoNominal := 1.7e308;
  Exigir(Motor.Inicializar(@Parameters) = MOTOR_OK, 'inicializar extreme finito supply');
  SavedMask := GetExceptionMask;
  Exigir(Motor.Avancar(100) = MOTOR_ERRO_NUMERICO, 'Fortran transbordamento reported sem Pascal exception');
  Exigir(GetExceptionMask = SavedMask, 'caller FP exception mask restaurado');
  CloseTo(RPM, 0, 0, 'transbordamento passo preserva estado');
  Exigir(Motor.Inicializar() = MOTOR_OK, 'restaurar padrão modelo');
  Motor.Descarregar;
  Exigir(not Motor.Carregada and not Motor.Inicializada, 'descarregar limpa estado');
  Valor := 123;
  I := 0;
  try Motor.LerCorrente(Valor); except on E: EErroBibliotecaMotor do I := 1; end;
  Exigir((I = 1) and (Valor = 123), 'nenhum chamadas depois descarregamento');
  Motor.Carregar;
  Exigir(Motor.Inicializar() = MOTOR_OK, 'recarregar e inicializar');
  CloseTo(RPM, 0, 0, 'recarregado inicial estado');
end;

begin
  Motor := TBibliotecaMotor.Create;
  try
    try
      TestLoading;
      TestPhysics;
      TestInvalid;
      WriteLn('Todas as ', Verificacoes, ' verificações Pascal/Fortran aprovadas.');
    except on E: Exception do begin
      WriteLn(StdErr, E.Message);
      ExitCode := 1;
    end; end;
  finally Motor.Free; end;
end.
