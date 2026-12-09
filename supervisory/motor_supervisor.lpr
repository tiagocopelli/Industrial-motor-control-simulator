program motor_supervisor;
{$mode objfpc}{$codepage utf8}{$H+}
uses Interfaces, Forms, Windows, Dialogs, main_form;
var Instance: THandle;
begin
  { Um único processo da GUI possui a planta Fortran e o trabalhador serial. }
  Instance := CreateMutexW(nil,False,'Local\IndustrialMotorControlSimulator.Supervisor');
  if (Instance = 0) or (GetLastError = ERROR_ALREADY_EXISTS) then begin
    MessageDlg('Supervisório do Motor','Outra instância do supervisório já está em execução.',mtError,[mbOK],0); Halt(1);
  end;
  try
    Application.Title := 'Simulador Industrial de Controle de Motores';
    Application.Scaled := True;
    Application.Initialize;
    Application.CreateForm(TFormularioPrincipal,FormularioPrincipal);
    FormularioPrincipal.Show;
    Application.Run;
  finally CloseHandle(Instance); end;
end.
