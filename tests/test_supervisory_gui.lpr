program test_supervisory_gui;
{$mode objfpc}{$codepage utf8}{$H+}
uses Interfaces, Forms, Classes, SysUtils, Windows, StdCtrls, ExtCtrls, Graphics,
  TAGraph, TASeries, main_form, hil_worker, data_logger, protocol;
type
  TValidacaoGUI = class
    Timer: TTimer;
    Cenario, NomeSaida: string;
    Etapa: Integer;
    Inicio: QWord;
    Alterado: Boolean;
    procedure Atualizar(Sender: TObject);
    procedure Concluir(const S: TInstantaneoTrabalhador; Falhou: Boolean);
    procedure CloseReport(Sender: TObject; var CloseAction: TCloseAction);
  end;
var Verificacoes: Integer; Validador: TValidacaoGUI;
procedure Exigir(Valor: Boolean; const TextoMensagem: string);
begin Inc(Verificacoes); if not Valor then raise Exception.Create(TextoMensagem); end;
procedure TestarGraficos;
var Series: array[0..4] of TLineSeries; Amostras: TVetorAmostras; I: Integer;
begin
  for I := 0 to 4 do Series[I] := TLineSeries.Create(nil);
  try
    SetLength(Amostras,LIMITE_PONTOS_GRAFICO+37);
    for I := 0 to High(Amostras) do begin
      Amostras[I] := Default(TAmostraHIL); Amostras[I].TempoReal := I*0.02;
      Amostras[I].Velocidade := I; Amostras[I].Referencia := 1500;
    end;
    AdicionarAmostrasGraficos(Series,Amostras);
    for I := 0 to 4 do Exigir(Series[I].Count=LIMITE_PONTOS_GRAFICO,'gráfico memória limitado');
    Exigir(Abs(Series[0].GetXValue(0)-0.74)<1e-9,'antigo plotted ponto descartado');
    Exigir(Series[0].GetYValue(LIMITE_PONTOS_GRAFICO-1)=High(Amostras),'velocidade series fiel');
    Exigir(Series[1].GetYValue(0)=1500,'referência separada');
    for I := 0 to 4 do begin Series[I].Clear; Exigir(Series[I].Count=0,'gráfico limpar'); end;
  finally for I := 0 to 4 do Series[I].Free; end;
end;
procedure ClickButton(const Nome: string);
var Button: TButton;
begin
  Button := TButton(FormularioPrincipal.FindComponent(Nome));
  Exigir((Button<>nil) and Button.Enabled,'botão habilitado: '+Nome); Button.Click;
end;
procedure EditValue(const Nome, Valor: string);
begin TEdit(FormularioPrincipal.FindComponent(Nome)).Text := Valor; end;
procedure TValidacaoGUI.Concluir(const S: TInstantaneoTrabalhador; Falhou: Boolean);
var Relatorio: TStringList; I: Integer; M: TResumoHIL;
begin
  Etapa := 99; Timer.Enabled := False; M := S.Resumo;
  Relatorio := TStringList.Create;
  try
    Relatorio.Add('cenario='+Cenario); Relatorio.Add('CSV='+S.CaminhoCSV);
    Relatorio.Add('state='+TextoEstado(S.Estado)); Relatorio.Add('parada_confirmada='+BoolToStr(S.ParadaConfirmada,True));
    Relatorio.Add('falha_bloqueada='+BoolToStr(S.FalhaBloqueada,True)); Relatorio.Add('detail='+S.Detalhe);
    Relatorio.Add(Format('amostras=%d prazos_perdidos=%d decorrido_s=%.9f media_ms=%.9f maximo_ms=%.9f rms_jitter_ms=%.9f rmse_rpm=%.9f',
      [M.Amostras,M.PrazosPerdidos,M.Duracao,M.PeriodoMedioMs,M.PeriodoMaximoMs,M.RMSVariacaoMs,M.RMSE],FormatoDecimal));
    Relatorio.Add('subida_s='+TextoMetrica(M.TempoSubida)+' acomodacao_s='+TextoMetrica(M.TempoAcomodacao)+
      ' sobressinal_pct='+TextoMetrica(M.SobressinalPct)+' erro_regime_rpm='+TextoMetrica(M.ErroRegime));
    for I := 0 to 4 do Relatorio.Add('chart_'+IntToStr(I)+'_points='+IntToStr(FormularioPrincipal.QuantidadePontosGrafico(I)));
    Relatorio.SaveToFile(NomeSaida+'.results.txt');
    for I := 0 to Relatorio.Count-1 do WriteLn(Relatorio[I]);
    if not Falhou then begin
      for I := 0 to 3 do
        TChart(FormularioPrincipal.FindComponent('GraficoTempoReal'+IntToStr(I))).SaveToFile(TPortableNetworkGraphic,
          NomeSaida+'.chart-'+IntToStr(I)+'.png');
      Exigir(S.ParadaConfirmada and not S.FalhaBloqueada,'normal GUI PARAR');
      Exigir(M.Amostras>0,'GUI sessão possui medido amostras');
      Exigir(not TButton(FormularioPrincipal.FindComponent('BotaoParar')).Enabled,'PARAR desabilitado depois run');
      for I := 0 to 4 do Exigir(FormularioPrincipal.QuantidadePontosGrafico(I)<=LIMITE_PONTOS_GRAFICO,'GUI gráfico bound');
    end else ExitCode := 1;
  finally Relatorio.Free; if Cenario <> 'fechar' then FormularioPrincipal.Close; end;
end;
procedure TValidacaoGUI.CloseReport(Sender: TObject; var CloseAction: TCloseAction);
begin
  if Etapa <> 99 then Concluir(FormularioPrincipal.InstantaneoAtual,False);
end;
procedure TValidacaoGUI.Atualizar(Sender: TObject);
var S: TInstantaneoTrabalhador;
begin
  try
    S := FormularioPrincipal.InstantaneoAtual;
    if (S.Estado = etFalha) or (GetTickCount64-Inicio>60000) then begin Concluir(S,True); Exit; end;
    case Etapa of
      0: begin
        Exigir(not TButton(FormularioPrincipal.FindComponent('BotaoIniciar')).Enabled,'desconectado INICIAR desabilitado');
        EditValue('CampoSaida',NomeSaida);
        if Cenario <> 'base' then EditValue('CampoReferencia','1000');
        if Cenario = 'fechar' then EditValue('CampoDuracao','60');
        ClickButton('BotaoConectar'); Etapa := 1;
      end;
      1: if (S.Estado = etPronto) and TButton(FormularioPrincipal.FindComponent('BotaoIniciar')).Enabled then
        begin ClickButton('BotaoIniciar'); Etapa := 2; end;
      2: begin
        if S.Estado = etExecutando then begin
          Exigir(not TButton(FormularioPrincipal.FindComponent('BotaoIniciar')).Enabled,'EM_EXECUCAO INICIAR desabilitado');
          if (Cenario = 'fechar') and (S.Amostra.TempoReal >= 1) then begin
            Etapa := 98; Timer.Enabled := False; FormularioPrincipal.Close; Exit;
          end;
          if not Alterado and (S.Amostra.TempoReal>=5) then begin
            if Cenario = 'referencia' then begin EditValue('CampoReferencia','1500'); ClickButton('BotaoReferencia'); end;
            if Cenario = 'carga' then begin EditValue('CampoCarga','0.05'); ClickButton('BotaoCarga'); end;
            Alterado := True;
          end;
        end;
        if (S.Estado=etPronto) and (S.Resumo.Amostras>0) and
          not TButton(FormularioPrincipal.FindComponent('BotaoParar')).Enabled then Concluir(S,False);
      end;
    end;
  except on E: Exception do begin
    WriteLn(StdErr,'Falha na validação da interface: ',E.Message); ExitCode := 1;
    Timer.Enabled := False; FormularioPrincipal.Close;
  end; end;
end;
begin
  try
    Application.Initialize; TestarGraficos;
    if ParamCount = 0 then WriteLn('Todas as ',Verificacoes,' verificações determinísticas dos gráficos nativos aprovadas.')
    else begin
      if (ParamCount<>3) or (ParamStr(1)<>'--fisico') or
        not ((ParamStr(2)='base') or (ParamStr(2)='referencia') or (ParamStr(2)='carga') or (ParamStr(2)='fechar')) then
        raise Exception.Create('Uso: test_supervisory_gui.exe [--fisico base|referencia|carga|fechar absolute-new-output.csv]');
      Validador := TValidacaoGUI.Create;
      try
        Validador.Cenario := ParamStr(2); Validador.NomeSaida := ExpandFileName(ParamStr(3));
        if FileExists(Validador.NomeSaida) then raise Exception.Create('Não é permitido substituir a saída existente.');
        Application.CreateForm(TFormularioPrincipal,FormularioPrincipal); FormularioPrincipal.Show;
        if Validador.Cenario = 'fechar' then FormularioPrincipal.OnClose := @Validador.CloseReport;
        Validador.Inicio := GetTickCount64;
        Validador.Timer := TTimer.Create(nil); Validador.Timer.Interval := 150; Validador.Timer.OnTimer := @Validador.Atualizar;
        Application.Run;
        WriteLn('Verificações da interface concluídas: ',Verificacoes);
      finally Validador.Timer.Free; Validador.Free; end;
    end;
  except on E: Exception do begin WriteLn(StdErr,E.ClassName,': ',E.Message); ExitCode := 1; end; end;
end.
