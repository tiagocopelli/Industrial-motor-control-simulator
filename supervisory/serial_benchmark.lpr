program serial_benchmark;
{$mode objfpc}{$codepage utf8}{$H+}
uses Windows, SysUtils, Math, serial_comm, protocol, motor_api;
type
  TObservation = record RTT, WriteMs, ReadMs: Double; end;
const
  Commands: array[0..5] of RawByteString = ('TESTAR','VERSAO','ESTADO','MEDICAO:0','LER_SAIDA','TELEMETRIA');
  Replies: array[0..5] of RawByteString = ('PRONTO','VERSAO:0.5.0','ESTADO:PARADO,0',
    'OK:MEDICAO:0','SAIDA:0.000','TELEMETRIA:PARADO,0,0,0.000');
var
  Porta: TPortaSerial;
  Frequencia: Int64;
  ArquivoBruto, ArquivoResumo: TextFile;
  Iteracoes, PrazoMs, I, J, C, Expiracoes, Erros, Sucessos: Integer;
  NomePorta, NomeSaida, NomeResumo, NomeOpcao, Valor, Estado, Detalhe: string;
  Observacoes: array of TObservation;
  Ordenados: array of Double;
  Start, Enviado, Concluir, RTT, Total: Double;
  Resposta: RawByteString;
  Falhou, BrutoAberto, ResumoAberto: Boolean;
function Segundos: Double;
var Contador: Int64;
begin
  Contador := 0;
  if not QueryPerformanceCounter(Contador) then raise Exception.Create('Falha no contador de alta resolução.');
  Result := Contador / Frequencia;
end;
function CSV(const Texto: string): string;
begin Result := '"' + StringReplace(Texto, '"', '""', [rfReplaceAll]) + '"'; end;
procedure Ordenar(var Valores: array of Double; Left, Right: Integer);
var A, B: Integer; Pivot, Temp: Double;
begin
  A := Left; B := Right; Pivot := Valores[(Left + Right) div 2];
  repeat
    while Valores[A] < Pivot do Inc(A);
    while Valores[B] > Pivot do Dec(B);
    if A <= B then begin Temp := Valores[A]; Valores[A] := Valores[B]; Valores[B] := Temp; Inc(A); Dec(B); end;
  until A > B;
  if Left < B then Ordenar(Valores, Left, B);
  if A < Right then Ordenar(Valores, A, Right);
end;
function Percentil(P: Double): Double;
begin Result := Ordenados[Max(0, Ceil(P * Length(Ordenados)) - 1)]; end;
procedure Executar;
var LeftMs: Integer;
begin
  NomePorta := 'COM11'; Iteracoes := 100; PrazoMs := 2000; NomeSaida := 'serial-latency-pascal.csv';
  I := 1;
  while I <= ParamCount do begin
    NomeOpcao := ParamStr(I);
    if NomeOpcao = '--ajuda' then begin
      WriteLn('serial_benchmark.exe [--porta COM11] [--quantidade 100] [--prazo-ms 2000] [--saida file.csv]'); Exit;
    end;
    if I = ParamCount then raise Exception.Create('Valor da opção ausente.');
    Valor := ParamStr(I+1);
    if NomeOpcao = '--porta' then NomePorta := Valor
    else if NomeOpcao = '--quantidade' then Iteracoes := StrToInt(Valor)
    else if NomeOpcao = '--prazo-ms' then PrazoMs := StrToInt(Valor)
    else if NomeOpcao = '--saida' then NomeSaida := Valor
    else raise Exception.Create('Opção desconhecida: '+NomeOpcao);
    Inc(I,2);
  end;
  if (Iteracoes < 100) or (Iteracoes > 100000) then raise Exception.Create('A quantidade deve estar entre 100 e 100000.');
  if (PrazoMs < 1) or (PrazoMs > 60000) then raise Exception.Create('Prazo inválido.');
  Frequencia := 0;
  if not QueryPerformanceFrequency(Frequencia) or (Frequencia <= 0) then raise Exception.Create('Contador de alta resolução indisponível.');
  NomeSaida := TBibliotecaMotor.CaminhoAplicacao(NomeSaida);
  NomeResumo := ChangeFileExt(NomeSaida, '') + '-summary.csv';
  if FileExists(NomeSaida) or FileExists(NomeResumo) then raise Exception.Create('Não é permitido substituir resultados existentes.');
  Porta := TPortaSerial.Create;
  try
    AssignFile(ArquivoBruto, NomeSaida); Rewrite(ArquivoBruto); BrutoAberto := True;
    AssignFile(ArquivoResumo, NomeResumo); Rewrite(ArquivoResumo); ResumoAberto := True;
    WriteLn(ArquivoBruto, 'comando,iteracao,ida_volta_ms,escrita_ms,recepcao_ms,situacao,resposta');
    WriteLn(ArquivoResumo, 'comando,tentativas,sucessos,expiracoes,erros,media_ms,mediana_ms,p95_ms,p99_ms,minimo_ms,maximo_ms');
    Porta.Abrir(NomePorta); Sleep(2000); Porta.DescartarEntrada;
    TSessaoProtocolo.ConferirResposta(Porta.TrocarMensagem('PARAR', PrazoMs), 'OK:PARAR');
    TSessaoProtocolo.ConferirResposta(Porta.TrocarMensagem('DEFINIR_RPM:0', PrazoMs), 'OK:0');
    TSessaoProtocolo.ConferirResposta(Porta.TrocarMensagem('MEDICAO:0', PrazoMs), 'OK:MEDICAO:0');
    for C := 0 to High(Commands) do begin
      for J := 1 to 5 do TSessaoProtocolo.ConferirResposta(Porta.TrocarMensagem(Commands[C], PrazoMs), Replies[C]);
      SetLength(Observacoes, Iteracoes); Sucessos := 0; Expiracoes := 0; Erros := 0;
      for J := 1 to Iteracoes do begin
        Start := Segundos; Enviado := Start; Concluir := Start; Estado := 'ok'; Detalhe := '';
        try
          Porta.EnviarComando(Commands[C], PrazoMs); Enviado := Segundos;
          LeftMs := Floor(PrazoMs - (Enviado - Start) * 1000);
          if LeftMs <= 0 then raise EPrazoSerialExpirado.Create('A escrita consumiu o prazo da troca serial.');
          Resposta := Porta.LerLinha(LeftMs); Concluir := Segundos;
          TSessaoProtocolo.ConferirResposta(Resposta, Replies[C]);
          Detalhe := string(Resposta);
          Observacoes[Sucessos].RTT := (Concluir - Start) * 1000;
          Observacoes[Sucessos].WriteMs := (Enviado - Start) * 1000;
          Observacoes[Sucessos].ReadMs := (Concluir - Enviado) * 1000; Inc(Sucessos);
        except
          on E: EPrazoSerialExpirado do begin Inc(Expiracoes); Estado := 'expiracao'; Detalhe := E.Message; Falhou := True; end;
          on E: Exception do begin Inc(Erros); Estado := 'erro'; Detalhe := E.Message; Falhou := True; end;
        end;
        if Falhou then Concluir := Segundos;
        RTT := (Concluir - Start) * 1000;
        WriteLn(ArquivoBruto, Format('%s,%d,%.9f,%.9f,%.9f,%s,%s', [CSV(string(Commands[C])), J, RTT,
          (Enviado-Start)*1000, (Concluir-Enviado)*1000, Estado, CSV(Detalhe)], FormatoDecimal));
        if Falhou then Break; { Não reconectar nem reenviar após uma transação de resultado incerto. }
      end;
      SetLength(Ordenados, Sucessos); Total := 0;
      for I := 0 to Sucessos - 1 do begin Ordenados[I] := Observacoes[I].RTT; Total := Total + Ordenados[I]; end;
      if Sucessos > 0 then begin
        Ordenar(Ordenados, 0, Sucessos - 1);
        if Odd(Sucessos) then RTT := Ordenados[Sucessos div 2]
        else RTT := (Ordenados[Sucessos div 2 - 1] + Ordenados[Sucessos div 2]) / 2;
        WriteLn(ArquivoResumo, Format('%s,%d,%d,%d,%d,%.9f,%.9f,%.9f,%.9f,%.9f,%.9f',
          [CSV(string(Commands[C])), Sucessos+Expiracoes+Erros, Sucessos, Expiracoes, Erros,
           Total/Sucessos, RTT, Percentil(0.95), Percentil(0.99), Ordenados[0], Ordenados[Sucessos-1]], FormatoDecimal));
        WriteLn(Format('%s: n=%d média=%.3f mediana=%.3f p95=%.3f p99=%.3f mínimo=%.3f máximo=%.3f ms expiracoes=%d erros=%d',
          [Commands[C],Sucessos,Total/Sucessos,RTT,Percentil(0.95),Percentil(0.99),Ordenados[0],Ordenados[Sucessos-1],Expiracoes,Erros],FormatoDecimal));
      end else WriteLn(ArquivoResumo, Format('%s,%d,0,%d,%d,N/D,N/D,N/D,N/D,N/D,N/D',
        [CSV(string(Commands[C])),Expiracoes+Erros,Expiracoes,Erros],FormatoDecimal));
      Flush(ArquivoBruto); Flush(ArquivoResumo);
      if Falhou then Break;
    end;
    if Falhou then raise Exception.Create('Medição interrompida após uma transação com falha; resultados parciais salvos.');
  finally
    if Porta.EstaAberta then begin try Porta.TrocarMensagem('PARAR', PrazoMs); except end; end;
    Porta.Free;
    if BrutoAberto then CloseFile(ArquivoBruto);
    if ResumoAberto then CloseFile(ArquivoResumo);
  end;
end;
begin
  try Executar;
  except on E: Exception do begin WriteLn(StdErr, 'FALHA NA MEDIÇÃO DE DESEMPENHO: ',E.Message); ExitCode := 1; end; end;
end.

