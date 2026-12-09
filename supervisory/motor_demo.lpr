program motor_demo;

{$mode objfpc}{$codepage utf8}{$H+}

uses SysUtils, Math, motor_api;

procedure Executar;
var
  Motor: TBibliotecaMotor;
  Configuracoes: TFormatSettings;
  CicloAtivo, TorqueCarga, RPM, Corrente, Torque, TimeS: Double;
  NomeSaida, NomeBiblioteca, NomeOpcao, Valor: string;
  ArquivoSaida: TextFile;
  I, StepIndex: Integer;

  procedure Check(Codigo: LongInt; const Operacao: string);
  begin
    if Codigo <> MOTOR_OK then raise Exception.CreateFmt('%s falhou com o código %d.', [Operacao, Codigo]);
  end;

  function Numero(const Texto: string): Double;
  begin
    if not TryStrToFloat(Texto, Result, Configuracoes) then
      raise Exception.Create('Número inválido: ' + Texto);
    if IsNan(Result) or IsInfinite(Result) then raise Exception.Create('Os números devem ser finitos.');
  end;

  procedure WriteRow;
  begin
    Check(Motor.LerRPM(RPM), 'GetRPM');
    Check(Motor.LerCorrente(Corrente), 'GetCurrent');
    Check(Motor.LerTorque(Torque), 'GetTorque');
    WriteLn(ArquivoSaida, Format('%.17g,%.17g,%.17g,%.17g,%.17g,%.17g',
      [TimeS, CicloAtivo, RPM, Corrente, Torque, TorqueCarga], Configuracoes));
  end;

begin
  Configuracoes := DefaultFormatSettings;
  Configuracoes.DecimalSeparator := '.';
  Configuracoes.ThousandSeparator := #0;
  CicloAtivo := 50;
  TorqueCarga := 0;
  NomeSaida := 'motor_pascal.csv';
  NomeBiblioteca := 'motor_simulator.dll';
  I := 1;
  while I <= ParamCount do begin
    NomeOpcao := ParamStr(I);
    if NomeOpcao = '--ajuda' then begin
      WriteLn('Uso: motor_demo.exe [--ciclo-ativo 50] [--carga 0] [--saida motor_pascal.csv] [--dll motor_simulator.dll]');
      Exit;
    end;
    if I = ParamCount then raise Exception.Create('Valor da opção ausente.');
    Valor := ParamStr(I + 1);
    if NomeOpcao = '--ciclo-ativo' then CicloAtivo := Numero(Valor)
    else if NomeOpcao = '--carga' then TorqueCarga := Numero(Valor)
    else if NomeOpcao = '--saida' then NomeSaida := Valor
    else if NomeOpcao = '--dll' then NomeBiblioteca := Valor
    else raise Exception.Create('Opção desconhecida: ' + NomeOpcao);
    Inc(I, 2);
  end;
  if (CicloAtivo < 0) or (CicloAtivo > 100) then raise Exception.Create('O ciclo ativo deve estar entre 0 e 100.');
  NomeSaida := TBibliotecaMotor.CaminhoAplicacao(NomeSaida);
  Motor := TBibliotecaMotor.Create;
  try
    Motor.Carregar(NomeBiblioteca);
    WriteLn('Versão da biblioteca do motor: ', Motor.Versao);
    Check(Motor.Inicializar(), 'Initialize');
    Check(Motor.DefinirCarga(TorqueCarga), 'SetLoad');
    AssignFile(ArquivoSaida, NomeSaida);
    Rewrite(ArquivoSaida);
    try
      WriteLn(ArquivoSaida, 'tempo_s,ciclo_ativo_pct,velocidade_rpm,corrente_a,torque_nm,torque_carga_nm');
      TimeS := 0;
      WriteRow;
      for StepIndex := 1 to 500 do begin
        Check(Motor.Avancar(CicloAtivo, MOTOR_PERIODO), 'Step');
        TimeS := StepIndex * MOTOR_PERIODO;
        WriteRow;
      end;
    finally CloseFile(ArquivoSaida); end;
    WriteLn(Format('Velocidade final: %.6f RPM; corrente: %.6f A; Torque: %.6f N.m', [RPM, Corrente, Torque], Configuracoes));
    WriteLn('CSV: ', NomeSaida);
  finally Motor.Free; end;
end;

begin
  try Executar;
  except on E: Exception do begin
    WriteLn(StdErr, 'ERRO: ', E.Message);
    ExitCode := 1;
  end; end;
end.
