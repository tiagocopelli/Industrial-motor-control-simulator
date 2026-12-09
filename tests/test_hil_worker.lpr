program test_hil_worker;
{$mode objfpc}{$codepage utf8}{$H+}
uses Windows, Classes, SysUtils, Math, protocol, motor_api, data_logger, hil_controller, hil_worker;
type
  TRelogioTeste = class(TRelogioHIL)
    Valor: Double;
    function Segundos: Double; override;
    procedure WaitUntil(Alvo: Double); override;
  end;
  TProtocoloTeste = class(TSessaoProtocolo)
    Opened, Executando: Boolean;
    Referencia, Medicao: Integer;
    TelemetriaInvalida, ParadaInvalida, QuantidadeInicios: LongInt;
    Gate, Entrou: THandle;
    BloquearTeste: LongInt;
    procedure Conectar(const NomePorta: string); override;
    procedure Desconectar; override;
    procedure Sincronizar; override;
    function Conectada: Boolean; override;
    function Solicitar(const Comando: RawByteString; PrazoMs: Cardinal): RawByteString; override;
  end;
var Verificacoes: Integer;
procedure Exigir(Valor: Boolean; const TextoMensagem: string);
begin Inc(Verificacoes); if not Valor then raise Exception.Create(TextoMensagem); end;
function TRelogioTeste.Segundos: Double;
begin Result := Valor; end;
procedure TRelogioTeste.WaitUntil(Alvo: Double);
begin if Alvo > Valor then Valor := Alvo; Sleep(1); end;
procedure TProtocoloTeste.Conectar(const NomePorta: string);
begin Opened := True; end;
procedure TProtocoloTeste.Desconectar;
begin Opened := False; end;
procedure TProtocoloTeste.Sincronizar;
begin end;
function TProtocoloTeste.Conectada: Boolean;
begin Result := Opened; end;
function TProtocoloTeste.Solicitar(const Comando: RawByteString; PrazoMs: Cardinal): RawByteString;
begin
  if not Opened then raise EErroProtocolo.Create('simulado desconectado.');
  if (Comando = 'TESTAR') and (BloquearTeste <> 0) then begin
    SetEvent(Entrou);
    if WaitForSingleObject(Gate,3000) <> WAIT_OBJECT_0 then raise Exception.Create('teste gate timed out.');
    InterlockedExchange(BloquearTeste,0);
  end;
  if Comando = 'TESTAR' then Result := 'PRONTO'
  else if Comando = 'VERSAO' then Result := 'VERSAO:0.5.0'
  else if Comando = 'CRC16:123456789' then Result := 'CRC16:4B37'
  else if Comando = 'PARAR' then begin
    if ParadaInvalida <> 0 then begin Opened := False; raise EErroProtocolo.Create('simulado desconectar em PARAR.'); end;
    Executando := False; Result := 'OK:PARAR';
  end
  else if Comando = 'LER_SAIDA' then Result := 'SAIDA:0.000'
  else if Comando = 'ESTADO' then begin
    if Executando then Result := 'ESTADO:EM_EXECUCAO,' else Result := 'ESTADO:PARADO,';
    Result := Result+IntToStr(Referencia);
  end
  else if Comando = 'INICIAR' then begin Executando := True; InterlockedIncrement(QuantidadeInicios); Result := 'OK:INICIAR'; end
  else if Comando = 'REINICIAR_PID' then begin Executando := False; Result := 'OK:REINICIAR_PID'; end
  else if Copy(Comando,1,Length('DEFINIR_RPM:')) = 'DEFINIR_RPM:' then begin
    Referencia := StrToInt(Copy(Comando,Length('DEFINIR_RPM:')+1,MaxInt)); Result := 'OK:'+IntToStr(Referencia);
  end
  else if Copy(Comando,1,Length('MEDICAO:')) = 'MEDICAO:' then begin
    Medicao := StrToInt(Copy(Comando,Length('MEDICAO:')+1,MaxInt)); Result := 'OK:MEDICAO:'+IntToStr(Medicao);
  end
  else if Copy(Comando,1,Length('DEFINIR_PID:')) = 'DEFINIR_PID:' then Result := 'OK:DEFINIR_PID'
  else if Comando = 'TELEMETRIA' then begin
    if TelemetriaInvalida <> 0 then Exit('TELEMETRIA:malformed');
    Result := 'TELEMETRIA:EM_EXECUCAO,'+IntToStr(Referencia)+','+IntToStr(Medicao)+',20.000';
  end else raise EErroProtocolo.Create('inesperado simulado comando: '+Comando);
end;
procedure TestarEncerramentoSemInicio;
var Worker: TTrabalhadorHIL; Disponibilidade: TDisponibilidadeControles;
begin
  Worker := TTrabalhadorHIL.Create;
  Exigir(Worker.Repositorio.Ler.Estado=etDesconectado,'unstarted trabalhador é desconectado');
  Worker.Free;
  Exigir(True,'unstarted trabalhador unido e released');
  Worker := TTrabalhadorHIL.Create; Worker.Start; Worker.SolicitarSaida; Worker.WaitFor;
  try
    Exigir(Worker.Repositorio.Ler.Estado=etEncerrado,'encerrado trabalhador estado');
    Exigir(not Worker.EnviarSolicitacao(tcReiniciar,TControladorHIL.Padroes),'encerrado trabalhador rejeita comandos');
    Disponibilidade := ControlesPara(Worker.Repositorio.Ler); Exigir(not Disponibilidade.Reiniciar,'closed UI disables RESET');
  finally Worker.Free; end;
end;
function AguardarEstado(Worker: TTrabalhadorHIL; Estado: TEstadoTrabalhador): TInstantaneoTrabalhador;
var Limit: QWord;
begin
  Limit := GetTickCount64+5000;
  repeat
    Result := Worker.Repositorio.Ler;
    if Result.Estado = Estado then Exit;
    Sleep(1);
  until GetTickCount64 >= Limit;
  raise Exception.Create('estado espera: wanted '+TextoEstado(Estado)+', recebido '+TextoEstado(Result.Estado)+' / '+Result.Detalhe);
end;
procedure TestarFilas;
var Q: TFilaComandos; Item: TComandoTrabalhador; I: Integer; Repositorio: TRepositorioInstantaneos;
    S, CopiaLida: TInstantaneoTrabalhador; Amostra: TAmostraHIL; Amostras: TVetorAmostras; Registrar: TStringList;
    Disponibilidade: TDisponibilidadeControles;
begin
  Q := TFilaComandos.Create; Repositorio := TRepositorioInstantaneos.Create; Registrar := TStringList.Create;
  try
    Item := Default(TComandoTrabalhador); Item.Tipo := tcReferencia;
    for I := 0 to CAPACIDADE_COMANDOS-1 do begin Item.Configuracao.ReferenciaRPM := I; Exigir(Q.Enfileirar(Item),'fila capacidade'); end;
    Exigir(not Q.Enfileirar(Item),'fila transbordamento rejeitado');
    for I := 0 to CAPACIDADE_COMANDOS-1 do begin Exigir(Q.Desenfileirar(Item),'fila desenfileirar'); Exigir(Item.Configuracao.ReferenciaRPM=I,'FIFO'); end;
    Exigir(not Q.Desenfileirar(Item),'vazia fila'); Exigir(Q.Enfileirar(Item),'reutilizar fila'); Q.Limpar; Exigir(not Q.Desenfileirar(Item),'limpar fila');
    S := Default(TInstantaneoTrabalhador); S.Sessao := 1; S.Firmware := 'measured-version'; Repositorio.Publicar(S);
    Amostra := Default(TAmostraHIL);
    for I := 0 to CAPACIDADE_AMOSTRAS+19 do begin Amostra.TempoReal := I; Repositorio.AdicionarAmostra(Amostra); end;
    Repositorio.Publicar(S); Repositorio.Extrair(Amostras,Registrar,CopiaLida);
    Exigir(Length(Amostras)=CAPACIDADE_AMOSTRAS,'limitado amostras'); Exigir(CopiaLida.AmostrasDescartadas=20,'descartes mantido');
    Exigir(Amostras[0].TempoReal=20,'antigo descartado'); Exigir(CopiaLida.Firmware='measured-version','gerenciado instantâneo');
    Repositorio.Extrair(Amostras,Registrar,CopiaLida); Exigir(Length(Amostras)=0,'drain consumes');
    for I := 1 to 300 do Repositorio.Registrar('teste evento');
    Repositorio.Extrair(Amostras,Registrar,CopiaLida); Exigir(Registrar.Count=256,'limitado registro');
    S.Estado := etPronto; S.ParadaConfirmada := True; Exigir(PodeIniciar(S),'pronto iniciar');
    S.FalhaBloqueada := True; Exigir(not PodeIniciar(S),'falha bloqueia iniciar');
    S.FalhaBloqueada := False; S.ParadaConfirmada := False; Exigir(not PodeIniciar(S),'não-confirmado PARAR bloqueia iniciar');
    for I := Ord(Low(TEstadoTrabalhador)) to Ord(High(TEstadoTrabalhador)) do begin
      S.Estado := TEstadoTrabalhador(I); S.ParadaConfirmada := True;
      Exigir(PodeIniciar(S)=(S.Estado=etPronto),'estado admissão');
      Disponibilidade := ControlesPara(S);
      Exigir(Disponibilidade.Iniciar=PodeIniciar(S),'GUI INICIAR habilitação');
      Exigir(Disponibilidade.AtualizacaoAtiva=(S.Estado=etExecutando),'GUI live controles habilitação');
      Exigir(Disponibilidade.Parar=(S.Estado in [etIniciando,etExecutando]),'GUI PARAR habilitação');
    end;
  finally Registrar.Free; Repositorio.Free; Q.Free; end;
end;
procedure TestarValidacao;
var C: TConfiguracaoHIL; I: Integer; Invalido: Boolean;
begin
  C := TControladorHIL.Padroes; TTrabalhadorHIL.ValidarConfiguracaoGUI(C,False); Exigir(True,'defaults válido');
  for I := 0 to 8 do begin
    C := TControladorHIL.Padroes;
    case I of
      0: C.ReferenciaRPM := -1; 1: C.ReferenciaRPM := 3001; 2: C.DuracaoS := 0;
      3: C.PeriodoMs := 19; 4: C.PeriodoMs := 201; 5: C.Kp := -1;
      6: C.Ki := NaN; 7: C.TorqueCarga := Infinity; 8: C.NomePorta := 'COM0';
    end;
    Invalido := False;
    try TTrabalhadorHIL.ValidarConfiguracaoGUI(C,False); except Invalido := True; end;
    Exigir(Invalido,'inválido GUI configuração rejeitado');
  end;
end;
procedure TestarTrabalhador;
var Worker: TTrabalhadorHIL; Mock: TProtocoloTeste; Clock: TRelogioTeste; C: TConfiguracaoHIL;
    S: TInstantaneoTrabalhador; Limit: QWord; Gate, Entrou: THandle; NomeSaida: string;
begin
  Gate := CreateEvent(nil,True,False,nil); Entrou := CreateEvent(nil,True,False,nil);
  Mock := TProtocoloTeste.Create; Mock.Gate := Gate; Mock.Entrou := Entrou; Clock := TRelogioTeste.Create;
  Worker := TTrabalhadorHIL.Create(Mock,nil,Clock); Worker.Start;
  try
    C := TControladorHIL.Padroes; C.DuracaoS := 10;
    NomeSaida := 'gui-74/test-worker-'+IntToStr(GetTickCount64)+'.csv'; C.ArquivoSaida := NomeSaida;
    Exigir(not Worker.EnviarSolicitacao(tcIniciar,C),'iniciar while desconectado rejeitado');
    Exigir(Worker.EnviarSolicitacao(tcConectar,C),'connect enfileirado'); S := AguardarEstado(Worker,etPronto);
    Exigir(S.ParadaConfirmada and (S.SituacaoCRC='APROVADO / 4B37'),'real diagnóstico respostas verificado');
    InterlockedExchange(Mock.BloquearTeste,1);
    Exigir(Worker.EnviarSolicitacao(tcIniciar,C),'iniciar enfileirado');
    Exigir(WaitForSingleObject(Entrou,3000)=WAIT_OBJECT_0,'inicialização gate atingido');
    Worker.SolicitarParada; SetEvent(Gate); S := AguardarEstado(Worker,etPronto);
    Exigir(Mock.QuantidadeInicios=0,'cancel antes INICIAR never enables remote PID');
    Exigir(S.ParadaConfirmada and not S.PossuiAmostra,'cancelado inicialização limpa');
    C.ArquivoSaida := 'gui-74/test-worker-live-'+IntToStr(GetTickCount64)+'.csv';
    Exigir(Worker.EnviarSolicitacao(tcIniciar,C),'explícito reinício depois cancellation'); S := AguardarEstado(Worker,etExecutando);
    Exigir(S.PossuiAmostra and not S.ParadaConfirmada,'executando instantâneo de amostra');
    C.ReferenciaRPM := 1000; Exigir(Worker.EnviarSolicitacao(tcReferencia,C),'referencia enqueued');
    C.TorqueCarga := 0.05; Exigir(Worker.EnviarSolicitacao(tcCarga,C),'carga enqueued');
    Limit := GetTickCount64+3000;
    repeat S := Worker.Repositorio.Ler; Sleep(1); until ((S.Amostra.Referencia=1000) and (S.Amostra.Carga=0.05)) or (GetTickCount64>=Limit);
    Exigir(S.Amostra.Referencia=1000,'externo comando aplicado por coordinator');
    Exigir(S.Amostra.Carga=0.05,'enfileirado carga aplicado para real modelo');
    Worker.SolicitarParada; S := AguardarEstado(Worker,etPronto);
    Exigir(S.ParadaConfirmada and (S.CicloAtivoVirtual=0),'cancelado executando confirmado PARAR');
    Exigir(S.Resumo.Amostras>0,'concluído métricas mantido');
    Exigir(Worker.EnviarSolicitacao(tcReiniciar,C),'reiniciar enqueued'); S := AguardarEstado(Worker,etPronto);
    Exigir(not S.PossuiAmostra and (S.Resumo.Amostras=0),'reiniciar limpa current-session dados');
    C.ArquivoSaida := 'gui-74/test-worker-falha-'+IntToStr(GetTickCount64)+'.csv';
    Exigir(Worker.EnviarSolicitacao(tcIniciar,C),'falha run enfileirado'); S := AguardarEstado(Worker,etExecutando);
    InterlockedExchange(Mock.TelemetriaInvalida,1); InterlockedExchange(Mock.ParadaInvalida,1);
    S := AguardarEstado(Worker,etFalha);
    Exigir(S.FalhaBloqueada and (S.CicloAtivoVirtual=0),'falha saída e latch');
    Exigir(not S.ParadaConfirmada,'desconectar não-pode afirmar PARAR');
    Exigir(Pos('NÃO CONFIRMADA',S.Detalhe)>0,'parada não confirmada explícita');
    C.ArquivoSaida := 'gui-74/unused.csv'; Exigir(not Worker.EnviarSolicitacao(tcIniciar,C),'falha não-pode automático reinício');
    Exigir(not Worker.EnviarSolicitacao(tcConectar,C),'falha requires reconhecimento antes reconnect');
    Exigir(Worker.EnviarSolicitacao(tcReiniciar,C),'explícito falha reconhecimento'); S := AguardarEstado(Worker,etDesconectado);
    Exigir(not S.FalhaBloqueada,'acknowledged permanece desconectado');
  finally
    Worker.SolicitarSaida; Limit := GetTickCount64+5000;
    while not Worker.Finished and (GetTickCount64<Limit) do Sleep(1);
    Exigir(Worker.Finished,'trabalhador encerramento limitado in simulado teste');
    Worker.Free; CloseHandle(Gate); CloseHandle(Entrou);
  end;
end;
begin
  try
    SetExceptionMask([exInvalidOp,exDenormalized,exZeroDivide,exOverflow,exUnderflow,exPrecision]);
    TestarFilas; TestarValidacao; TestarTrabalhador; TestarEncerramentoSemInicio;
    WriteLn('Todas as ',Verificacoes,' verificações determinísticas da interface e do trabalhador aprovadas (serial e relógio simulados; DLL real).');
  except on E: Exception do begin WriteLn(StdErr,E.ClassName,': ',E.Message); ExitCode := 1; end; end;
end.
