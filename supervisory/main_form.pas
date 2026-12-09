unit main_form;
{$mode objfpc}{$codepage utf8}{$H+}
interface
uses Classes, SysUtils, Math, Windows, Forms, Controls, Graphics, Dialogs,
  StdCtrls, ExtCtrls, TAGraph, TASeries, TAChartUtils, protocol, motor_api,
  hil_controller, hil_worker, data_logger, serial_comm, spreadsheet_export;
type
  TFormularioPrincipal = class(TForm)
    procedure CriarFormulario(Sender: TObject);
    procedure ConsultarFechamento(Sender: TObject; var CanClose: Boolean);
    procedure DestruirFormulario(Sender: TObject);
    procedure RedimensionarFormulario(Sender: TObject);
    function InstantaneoAtual: TInstantaneoTrabalhador;
    function QuantidadePontosGrafico(Index: Integer): Integer;
  private
    FTrabalhador: TTrabalhadorHIL;
    FTemporizador: TTimer;
    FFechando, FAvisoExibido: Boolean;
    FSessao: Integer;
    FPorta: TComboBox;
    FReferenciaEdit, FCarga, FDuracao, FPeriodo, FKp, FKi, FKd, FSaida: TEdit;
    FConectar, FDesconectar, FInicio, FParar, FReiniciar, FBotaoReferencia, FAplicarCarga, FExportar: TButton;
    FIndicador, FSeguranca, FDiagnosticos, FArquivo: TLabel;
    FTelemetria, FAreaGraficos, FMetricas: TPanel;
    FCartoes: array[0..11] of TPanel;
    FValores: array[0..11] of TLabel;
    FValoresMetricas: array[0..8] of TLabel;
    FGraficos: array[0..3] of TChart;
    FSeries: array[0..4] of TLineSeries;
    FRegistro: TMemo;
    function Configuracao: TConfiguracaoHIL;
    procedure Atualizar(Sender: TObject);
    procedure AoConectar(Sender: TObject);
    procedure AoDesconectar(Sender: TObject);
    procedure AoIniciar(Sender: TObject);
    procedure AoParar(Sender: TObject);
    procedure AoReiniciar(Sender: TObject);
    procedure AoDefinirReferencia(Sender: TObject);
    procedure AoDefinirCarga(Sender: TObject);
    procedure AoEscolherCaminho(Sender: TObject);
    procedure AoExportar(Sender: TObject);
    procedure AoExportarRegistro(Sender: TObject);
    procedure AtualizarPortas(Sender: TObject);
    procedure LimparGraficos(Sender: TObject);
    procedure Exibir(const S: TInstantaneoTrabalhador);
    procedure ExibirErro(E: Exception);
    procedure AdicionarEvento(const TextoMensagem: string);
    procedure AdicionarAmostras(const Amostras: TVetorAmostras);
  end;
var FormularioPrincipal: TFormularioPrincipal;
procedure AdicionarAmostrasGraficos(const Series: array of TLineSeries; const Amostras: TVetorAmostras);
implementation
{$R *.lfm}
const
  BACK = $001B140F;
  SURFACE = $002A2118;
  CARD = $00382A1E;
  TEXT_COLOR = $00F5EBE2;
  MUTED = $00B6A08B;
  ACCENT = $00DBD238;
  GREEN = $0090DC61;
  WARNING = $0067BAFF;
  RED = $007F78FA;
function Panel(Owner: TComponent; Parent: TWinControl; Color: TColor): TPanel;
begin
  Result := TPanel.Create(Owner); Result.Parent := Parent; Result.BevelOuter := bvNone;
  Result.Color := Color; Result.ParentBackground := False;
end;
function LabelAt(Owner: TComponent; Parent: TWinControl; const Texto: string;
  X, Y, Size: Integer; Color: TColor = TEXT_COLOR): TLabel;
begin
  Result := TLabel.Create(Owner); Result.Parent := Parent; Result.Caption := Texto;
  Result.Left := X; Result.Top := Y; Result.Font.Name := 'Segoe UI';
  Result.Font.Size := Size; Result.Font.Color := Color;
end;
function ButtonAt(Owner: TComponent; Parent: TWinControl; const Texto: string;
  X, Y, Width: Integer; Click: TNotifyEvent): TButton;
begin
  Result := TButton.Create(Owner); Result.Parent := Parent; Result.Caption := Texto;
  Result.SetBounds(X,Y,Width,30); Result.OnClick := Click;
  Result.Font.Name := 'Segoe UI'; Result.Font.Size := 9;
end;
function EditAt(Owner: TComponent; Parent: TWinControl; const Caption, Valor: string;
  Y: Integer): TEdit;
begin
  LabelAt(Owner, Parent, Caption, 14, Y+5, 9, MUTED);
  Result := TEdit.Create(Owner); Result.Parent := Parent; Result.Text := Valor;
  Result.SetBounds(148,Y,122,27); Result.Color := CARD; Result.Font.Color := TEXT_COLOR;
end;
function Numero(const Texto: string): Double;
begin
  if not TryStrToFloat(Texto, Result, FormatoDecimal) or not Finito(Result) then
    raise EErroHIL.Create('Informe um número finito usando ponto decimal.');
end;
procedure TFormularioPrincipal.CriarFormulario(Sender: TObject);
const
  CardNames: array[0..11] of string = ('REFERÊNCIA / RPM','VELOCIDADE / RPM',
    'ERRO / RPM','CICLO ATIVO / %','CORRENTE / A','TORQUE DO MOTOR / N.m',
    'TORQUE DE CARGA / N.m','PERÍODO DO CICLO / ms','VARIAÇÃO / ms','DECORRIDO / s','CONTROLADOR','IDADE DA MEDIÇÃO / ms');
  MetricNames: array[0..8] of string = ('Tempo de subida / s','Acomodação +/-2% / s','Sobressinal / %',
    'Erro em regime / RPM','RMSE / RPM','Período médio / ms','Período máximo / ms','RMS da variação / ms','Prazos perdidos');
  ChartNames: array[0..3] of string = ('Resposta de velocidade / RPM','Saída de controle / %','Corrente do motor / A','Torque do motor / N.m');
  SeriesNames: array[0..4] of string = ('Velocidade do motor','Referência','Ciclo ativo','Corrente','Torque do motor');
var Header, Main, SideHost, Connection, Simulation, PID, Actions, OutputPanel, LogPanel: TPanel;
    Sidebar: TScrollBox; I, J: Integer; L: TLabel;
begin
  Constraints.MinWidth := 1100; Constraints.MinHeight := 760;
  Color := BACK; Font.Color := TEXT_COLOR;
  Header := Panel(Self, Self, BACK); Header.Align := alTop; Header.Height := 100;
  L := LabelAt(Self, Header, 'INDUSTRIAL  /  CONTROLE DE MOTORES', 24,14,10,ACCENT); L.Font.Style := [fsBold];
  LabelAt(Self, Header, 'Simulador Industrial de Controle de Motores', 24,33,23);
  LabelAt(Self, Header, 'Sistema Supervisório com Hardware na Malha', 26,73,10,MUTED);
  FIndicador := LabelAt(Self, Header, 'DESCONECTADO', 1100,25,13,MUTED);
  FIndicador.Anchors := [akTop, akRight]; FIndicador.Font.Style := [fsBold];
  Main := Panel(Self, Self, BACK); Main.Align := alClient;
  Sidebar := TScrollBox.Create(Self); Sidebar.Parent := Main; Sidebar.Align := alLeft;
  Sidebar.Width := 300; Sidebar.Color := SURFACE; Sidebar.BorderStyle := bsNone;
  Sidebar.HorzScrollBar.Visible := False;
  SideHost := Panel(Self, Sidebar, SURFACE); SideHost.SetBounds(0,0,284,850);
  Connection := Panel(Self, SideHost, SURFACE); Connection.SetBounds(0,0,284,165);
  LabelAt(Self, Connection, '01  CONFIGURAÇÕES DE CONEXÃO',14,14,10,ACCENT);
  FPorta := TComboBox.Create(Self); FPorta.Parent := Connection; FPorta.SetBounds(14,44,130,28);
  FPorta.Color := CARD; FPorta.Font.Color := TEXT_COLOR; FPorta.Text := 'COM11';
  ButtonAt(Self, Connection, 'Atualizar portas',152,43,118,@AtualizarPortas);
  LabelAt(Self, Connection, '115200 baud  /  8N1  /  USB-UART0',14,81,9,MUTED);
  FConectar := ButtonAt(Self, Connection, 'Conectar',14,108,122,@AoConectar);
  FDesconectar := ButtonAt(Self, Connection, 'Desconectar',148,108,122,@AoDesconectar);
  Simulation := Panel(Self, SideHost, SURFACE); Simulation.SetBounds(0,165,284,224);
  LabelAt(Self, Simulation, '02  CONFIGURAÇÕES DA SIMULAÇÃO',14,5,10,ACCENT);
  FReferenciaEdit := EditAt(Self, Simulation,'Referência / RPM','1500',34);
  FCarga := EditAt(Self, Simulation,'Torque de carga / N.m','0',68);
  FDuracao := EditAt(Self, Simulation,'Duração / s','15',102);
  FPeriodo := EditAt(Self, Simulation,'Período nominal / ms','20',136);
  FBotaoReferencia := ButtonAt(Self, Simulation,'Aplicar referência',14,176,122,@AoDefinirReferencia);
  FAplicarCarga := ButtonAt(Self, Simulation,'Aplicar carga',148,176,122,@AoDefinirCarga);
  PID := Panel(Self, SideHost, SURFACE); PID.SetBounds(0,389,284,154);
  LabelAt(Self, PID, '03  CONFIGURAÇÃO DO PID',14,5,10,ACCENT);
  FKp := EditAt(Self, PID,'Kp','0.08',34); FKi := EditAt(Self, PID,'Ki','0.12',68);
  FKd := EditAt(Self, PID,'Kd','0.005',102);
  Actions := Panel(Self, SideHost, SURFACE); Actions.SetBounds(0,543,284,96);
  LabelAt(Self, Actions,'CONTROLE DO MOTOR VIRTUAL',14,6,10,ACCENT);
  FInicio := ButtonAt(Self, Actions,'Iniciar',14,34,80,@AoIniciar);
  FParar := ButtonAt(Self, Actions,'Parar',102,34,80,@AoParar);
  FReiniciar := ButtonAt(Self, Actions,'Reiniciar',190,34,80,@AoReiniciar);
  LabelAt(Self, Actions,'Ganhos provisórios. Sem reinício automático.',14,74,8,MUTED);
  OutputPanel := Panel(Self, SideHost, SURFACE); OutputPanel.SetBounds(0,639,284,194);
  LabelAt(Self, OutputPanel,'04  REGISTRO E EXPORTAÇÃO',14,5,10,ACCENT);
  LabelAt(Self, OutputPanel,'Saída CSV (novo arquivo por sessão)',14,32,9,MUTED);
  FSaida := TEdit.Create(Self); FSaida.Parent := OutputPanel; FSaida.SetBounds(14,55,256,28);
  FSaida.Color := CARD; FSaida.Font.Color := TEXT_COLOR;
  FSaida.Text := 'ensaio-'+FormatDateTime('yyyymmdd-hhnnss-zzz',Now)+'.csv';
  ButtonAt(Self, OutputPanel,'Escolher caminho',14,94,122,@AoEscolherCaminho);
  FExportar := ButtonAt(Self, OutputPanel,'Exportar tabela',148,94,122,@AoExportar);
  ButtonAt(Self, OutputPanel,'Limpar gráficos',14,135,122,@LimparGraficos);
  ButtonAt(Self, OutputPanel,'Salvar registro de eventos',148,135,122,@AoExportarRegistro);
  Main := Panel(Self, Main, BACK); Main.Align := alClient; Main.BorderSpacing.Left := 14; Main.BorderSpacing.Right := 14;
  FTelemetria := Panel(Self, Main, BACK); FTelemetria.Align := alTop; FTelemetria.Height := 154;
  for I := 0 to 11 do begin
    FCartoes[I] := Panel(Self, FTelemetria, CARD);
    LabelAt(Self, FCartoes[I],CardNames[I],10,9,8,MUTED);
    FValores[I] := LabelAt(Self, FCartoes[I],'N/D',10,29,19);
    if I in [1,3] then FValores[I].Font.Color := ACCENT;
  end;
  FDiagnosticos := LabelAt(Self, Main,'DIAGNÓSTICOS / Firmware: N/D / DLL do motor: N/D / CRC16: N/D',0,0,9,MUTED);
  FDiagnosticos.Align := alTop; FDiagnosticos.BorderSpacing.Top := 8; FDiagnosticos.BorderSpacing.Bottom := 6;
  FSeguranca := LabelAt(Self, Main,'Estado remoto não confirmado. Conecte para confirmar a parada.',0,0,10,WARNING);
  FSeguranca.Align := alTop; FSeguranca.BorderSpacing.Bottom := 8;
  LogPanel := Panel(Self, Main, BACK); LogPanel.Align := alBottom; LogPanel.Height := 126;
  LabelAt(Self, LogPanel,'REGISTRO DE EVENTOS',0,4,9,ACCENT);
  FArquivo := LabelAt(Self, LogPanel,'CSV: nenhuma sessão registrada',90,4,9,MUTED);
  FArquivo.AutoSize := False; FArquivo.SetBounds(90,4,800,20); FArquivo.Anchors := [akLeft,akTop,akRight];
  FRegistro := TMemo.Create(Self); FRegistro.Parent := LogPanel; FRegistro.Align := alBottom; FRegistro.Height := 98;
  FRegistro.ReadOnly := True; FRegistro.Color := SURFACE; FRegistro.Font.Name := 'Consolas';
  FRegistro.Font.Size := 9; FRegistro.Font.Color := MUTED; FRegistro.ScrollBars := ssVertical;
  FMetricas := Panel(Self, Main, BACK); FMetricas.Align := alBottom; FMetricas.Height := 106;
  LabelAt(Self, FMetricas,'MÉTRICAS DE DESEMPENHO / SESSÃO ATUAL',0,3,9,ACCENT);
  for I := 0 to 8 do begin
    FValoresMetricas[I] := LabelAt(Self, FMetricas,MetricNames[I]+': N/D',0,0,9);
    FValoresMetricas[I].Hint := MetricNames[I]; FValoresMetricas[I].ShowHint := True;
  end;
  FAreaGraficos := Panel(Self, Main, BACK); FAreaGraficos.Align := alClient;
  for I := 0 to 3 do begin
    FGraficos[I] := TChart.Create(Self); FGraficos[I].Parent := FAreaGraficos;
    FGraficos[I].Name := 'GraficoTempoReal'+IntToStr(I);
    FGraficos[I].BackColor := SURFACE; FGraficos[I].Color := SURFACE;
    FGraficos[I].Title.Text.Clear; FGraficos[I].Title.Text.Add(ChartNames[I]); FGraficos[I].Title.Visible := True;
    FGraficos[I].Title.Font.Color := TEXT_COLOR; FGraficos[I].Title.Font.Size := 10;
    FGraficos[I].Legend.Visible := True; FGraficos[I].Legend.Font.Color := MUTED;
    FGraficos[I].Legend.BackgroundBrush.Color := SURFACE;
    FGraficos[I].BottomAxis.Grid.Color := CARD; FGraficos[I].LeftAxis.Grid.Color := CARD;
    FGraficos[I].BottomAxis.Marks.LabelFont.Color := MUTED;
    FGraficos[I].LeftAxis.Marks.LabelFont.Color := MUTED;
    FGraficos[I].BottomAxis.Title.Caption := 'Tempo decorrido / s';
    FGraficos[I].BottomAxis.Title.LabelFont.Color := MUTED;
    FGraficos[I].BottomAxis.Title.Visible := True;
  end;
  for I := 0 to 4 do begin
    if I < 2 then J := 0 else J := I-1;
    FSeries[I] := TLineSeries.Create(Self); FSeries[I].Title := SeriesNames[I];
    FSeries[I].LinePen.Width := 2;
    if I = 1 then FSeries[I].SeriesColor := WARNING else FSeries[I].SeriesColor := ACCENT;
    FGraficos[J].AddSeries(FSeries[I]);
  end;
  FTrabalhador := TTrabalhadorHIL.Create; FTrabalhador.Start;
  FConectar.Name := 'BotaoConectar'; FInicio.Name := 'BotaoIniciar'; FParar.Name := 'BotaoParar';
  FReiniciar.Name := 'BotaoReiniciar'; FBotaoReferencia.Name := 'BotaoReferencia'; FAplicarCarga.Name := 'BotaoCarga';
  FReferenciaEdit.Name := 'CampoReferencia'; FCarga.Name := 'CampoCarga'; FDuracao.Name := 'CampoDuracao';
  FSaida.Name := 'CampoSaida';
  FTemporizador := TTimer.Create(Self); FTemporizador.Interval := 100; FTemporizador.OnTimer := @Atualizar;
  FTemporizador.Enabled := True; AtualizarPortas(nil); RedimensionarFormulario(nil); Exibir(FTrabalhador.Repositorio.Ler);
end;
procedure TFormularioPrincipal.RedimensionarFormulario(Sender: TObject);
var I, W, H: Integer;
begin
  if FTelemetria = nil then Exit;
  W := FTelemetria.ClientWidth div 6;
  for I := 0 to 11 do FCartoes[I].SetBounds((I mod 6)*W,(I div 6)*77, W-6,71);
  W := FAreaGraficos.ClientWidth div 2; H := FAreaGraficos.ClientHeight div 2;
  for I := 0 to 3 do FGraficos[I].SetBounds((I mod 2)*W,(I div 2)*H,Max(10,W-8),Max(10,H-8));
  W := FMetricas.ClientWidth div 3;
  for I := 0 to 8 do FValoresMetricas[I].SetBounds((I mod 3)*W,25+(I div 3)*24,W-8,22);
end;
function TFormularioPrincipal.Configuracao: TConfiguracaoHIL;
begin
  Result := TControladorHIL.Padroes; Result.NomePorta := FPorta.Text;
  if not TryStrToInt(FReferenciaEdit.Text,Result.ReferenciaRPM) then raise EErroHIL.Create('A referência deve ser um número inteiro.');
  Result.TorqueCarga := Numero(FCarga.Text); Result.DuracaoS := Numero(FDuracao.Text);
  Result.PeriodoMs := Numero(FPeriodo.Text); Result.Kp := Numero(FKp.Text);
  Result.Ki := Numero(FKi.Text); Result.Kd := Numero(FKd.Text); Result.ArquivoSaida := FSaida.Text;
end;
procedure TFormularioPrincipal.AdicionarEvento(const TextoMensagem: string);
begin
  FRegistro.Lines.Add(FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz',Now)+'  '+TextoMensagem);
  while FRegistro.Lines.Count > 500 do FRegistro.Lines.Delete(0);
end;
procedure TFormularioPrincipal.ExibirErro(E: Exception);
begin AdicionarEvento('ERRO: '+E.Message); MessageDlg('Erro de validação / operação',E.Message,mtError,[mbOK],0); end;
procedure TFormularioPrincipal.AoConectar(Sender: TObject);
var C: TConfiguracaoHIL;
begin
  try
    C := TControladorHIL.Padroes; C.NomePorta := FPorta.Text;
    if not FTrabalhador.EnviarSolicitacao(tcConectar,C) then raise EErroHIL.Create('A conexão não está disponível no estado atual.');
  except on E: Exception do ExibirErro(E); end;
end;
procedure TFormularioPrincipal.AoDesconectar(Sender: TObject);
begin FTrabalhador.SolicitarParada(True); AdicionarEvento('Desconexão solicitada; aguardando confirmação de encerramento.'); end;
procedure TFormularioPrincipal.AoIniciar(Sender: TObject);
begin
  try if not FTrabalhador.EnviarSolicitacao(tcIniciar,Configuracao) then raise EErroHIL.Create('Iniciar exige o estado PRONTO e uma parada confirmada.');
  except on E: Exception do ExibirErro(E); end;
end;
procedure TFormularioPrincipal.AoParar(Sender: TObject);
begin FTrabalhador.SolicitarParada; AdicionarEvento('Parada solicitada; confirmação remota pendente.'); end;
procedure TFormularioPrincipal.AoReiniciar(Sender: TObject);
begin
  try if not FTrabalhador.EnviarSolicitacao(tcReiniciar,TControladorHIL.Padroes) then raise EErroHIL.Create('Pare a sessão antes de reiniciar.');
  except on E: Exception do ExibirErro(E); end;
end;
procedure TFormularioPrincipal.AoDefinirReferencia(Sender: TObject);
var C: TConfiguracaoHIL;
begin
  try
    C := TControladorHIL.Padroes;
    if not TryStrToInt(FReferenciaEdit.Text,C.ReferenciaRPM) then raise EErroHIL.Create('A referência deve ser inteira.');
    if not FTrabalhador.EnviarSolicitacao(tcReferencia,C) then raise EErroHIL.Create('A fila de referências está cheia ou a sessão não está em execução.');
    AdicionarEvento('Alteração de referência enfileirada.');
  except on E: Exception do ExibirErro(E); end;
end;
procedure TFormularioPrincipal.AoDefinirCarga(Sender: TObject);
var C: TConfiguracaoHIL;
begin
  try
    C := TControladorHIL.Padroes; C.TorqueCarga := Numero(FCarga.Text);
    if not FTrabalhador.EnviarSolicitacao(tcCarga,C) then raise EErroHIL.Create('A fila de carga está cheia ou a sessão não está em execução.');
    AdicionarEvento('Alteração de carga enfileirada.');
  except on E: Exception do ExibirErro(E); end;
end;
procedure TFormularioPrincipal.AoEscolherCaminho(Sender: TObject);
var D: TSaveDialog;
begin
  D := TSaveDialog.Create(Self);
  try
    D.Title := 'Escolha um novo CSV para a sessão'; D.Filter := 'Arquivos CSV|*.csv'; D.DefaultExt := 'csv';
    D.FileName := TBibliotecaMotor.CaminhoAplicacao(FSaida.Text);
    if D.Execute then begin
      if FileExists(D.FileName) then raise EErroHIL.Create('Escolha um arquivo novo; os resultados existentes são preservados.');
      FSaida.Text := D.FileName;
    end;
  except on E: Exception do ExibirErro(E); end;
  D.Free;
end;
procedure TFormularioPrincipal.AoExportar(Sender: TObject);
var D: TSaveDialog; SourcePath, Destination: UnicodeString;
begin
  D := TSaveDialog.Create(Self);
  try
    SourcePath := UnicodeString(FTrabalhador.Repositorio.Ler.CaminhoCSV);
    if not FileExists(string(SourcePath)) then raise EErroHIL.Create('Nenhum CSV concluído está disponível.');
    D.Title := 'Exportar sessão concluída'; D.Filter := 'Planilha Excel com gráficos|*.xlsx|Cópia CSV (sem formatação)|*.csv';
    D.DefaultExt := 'xlsx'; D.FilterIndex := 1;
    D.FileName := ChangeFileExt(ExtractFileName(string(SourcePath)),'')+'-relatorio.xlsx';
    if D.Execute then begin
      if D.FilterIndex=1 then begin
        D.FileName := ChangeFileExt(D.FileName,'.xlsx');
        ExportarPlanilha(string(SourcePath),D.FileName);
        AdicionarEvento('Planilha Excel exportada: '+D.FileName);
        ShowMessage('Planilha criada com tabela formatada e quatro gráficos.'+#13#10+D.FileName);
      end else begin
      D.FileName := ChangeFileExt(D.FileName,'.csv');
      Destination := UnicodeString(D.FileName);
      if not Windows.CopyFileW(PWideChar(SourcePath),PWideChar(Destination),True) then
        raise EErroHIL.Create('Falha ao exportar: '+SysErrorMessage(GetLastError));
      AdicionarEvento('CSV exportado: '+D.FileName);
      end;
    end;
  except on E: Exception do ExibirErro(E); end;
  D.Free;
end;
procedure TFormularioPrincipal.AtualizarPortas(Sender: TObject);
var Buffer: array[0..65535] of WideChar; P: PWideChar; NomePorta, PreviousPort: string;
begin
  PreviousPort := FPorta.Text; FPorta.Items.Clear;
  if QueryDosDeviceW(nil,@Buffer[0],Length(Buffer)) <> 0 then begin
    P := @Buffer[0];
    while P^ <> #0 do begin
      NomePorta := UTF8Encode(UnicodeString(P));
      if Copy(NomePorta,1,3) = 'COM' then
        try TPortaSerial.CaminhoDispositivo(NomePorta); FPorta.Items.Add(NomePorta); except end;
      Inc(P,lstrlenW(P)+1);
    end;
  end else AdicionarEvento('Falha ao listar as portas: '+SysErrorMessage(GetLastError)+'. Informe uma porta COM manualmente.');
  FPorta.Text := PreviousPort;
end;
procedure TFormularioPrincipal.AoExportarRegistro(Sender: TObject);
var D: TSaveDialog;
begin
  D := TSaveDialog.Create(Self);
  try
    D.Title := 'Salvar registro de eventos'; D.Filter := 'Arquivos de registro|*.log'; D.DefaultExt := 'log';
    if D.Execute then begin
      if FileExists(D.FileName) then raise EErroHIL.Create('Escolha um novo arquivo de registro.');
      FRegistro.Lines.SaveToFile(D.FileName); AdicionarEvento('Registro exportado: '+D.FileName);
    end;
  except on E: Exception do ExibirErro(E); end;
  D.Free;
end;
procedure TFormularioPrincipal.LimparGraficos(Sender: TObject);
var I: Integer;
begin for I := 0 to 4 do FSeries[I].Clear; end;
procedure TFormularioPrincipal.AdicionarAmostras(const Amostras: TVetorAmostras);
begin AdicionarAmostrasGraficos(FSeries,Amostras); end;
procedure AdicionarAmostrasGraficos(const Series: array of TLineSeries; const Amostras: TVetorAmostras);
var S: TAmostraHIL; I: Integer;
begin
  if Length(Series) <> 5 then raise EErroHIL.Create('São necessárias cinco séries no gráfico.');
  for I := 0 to 4 do Series[I].BeginUpdate;
  try
    for S in Amostras do begin
      Series[0].AddXY(S.TempoReal,S.Velocidade); Series[1].AddXY(S.TempoReal,S.Referencia);
      Series[2].AddXY(S.TempoReal,S.CicloAtivo); Series[3].AddXY(S.TempoReal,S.Corrente);
      Series[4].AddXY(S.TempoReal,S.Torque);
      for I := 0 to 4 do while Series[I].Count > LIMITE_PONTOS_GRAFICO do Series[I].Delete(0);
    end;
  finally for I := 0 to 4 do Series[I].EndUpdate; end;
end;
procedure TFormularioPrincipal.Exibir(const S: TInstantaneoTrabalhador);
var I: Integer; Busy: Boolean; V: array[0..9] of Double; Disponibilidade: TDisponibilidadeControles;
    M: TResumoHIL;
begin
  Busy := S.Estado in [etConectando,etIniciando,etExecutando,etParando];
  Disponibilidade := ControlesPara(S);
  FIndicador.Caption := TextoEstado(S.Estado);
  if S.FalhaBloqueada then FIndicador.Font.Color := RED
  else if S.Estado in [etPronto,etExecutando] then FIndicador.Font.Color := GREEN else FIndicador.Font.Color := MUTED;
  FConectar.Enabled := Disponibilidade.Conectar and not FFechando;
  FDesconectar.Enabled := Disponibilidade.Desconectar and not FFechando;
  FInicio.Enabled := Disponibilidade.Iniciar and not FFechando;
  FParar.Enabled := Disponibilidade.Parar and not FFechando;
  FReiniciar.Enabled := Disponibilidade.Reiniciar and not FFechando;
  if FTrabalhador.Finished then begin FConectar.Enabled := False; FInicio.Enabled := False; FReiniciar.Enabled := False; end;
  FBotaoReferencia.Enabled := Disponibilidade.AtualizacaoAtiva and not FFechando; FAplicarCarga.Enabled := FBotaoReferencia.Enabled;
  FPorta.Enabled := S.Estado = etDesconectado;
  FKp.Enabled := not Busy; FKi.Enabled := not Busy; FKd.Enabled := not Busy;
  FDuracao.Enabled := not Busy; FPeriodo.Enabled := not Busy; FSaida.Enabled := not Busy;
  FExportar.Enabled := Disponibilidade.ExportarCSV and not FFechando;
  FDiagnosticos.Caption := 'DIAGNÓSTICOS / Firmware: '+S.Firmware+' / DLL do motor: '+S.VersaoMotor+
    '  /  CRC16: '+S.SituacaoCRC+' / Descartes na exibição: '+IntToStr(S.AmostrasDescartadas);
  if S.ParadaConfirmada then begin
    FSeguranca.Caption := 'Última parada remota confirmada / saída virtual zerada. '+S.Detalhe; FSeguranca.Font.Color := GREEN;
  end else if S.Estado = etExecutando then begin
    FSeguranca.Caption := 'EM EXECUÇÃO / limite de medição 400 ms / proteção do firmware 500 ms'; FSeguranca.Font.Color := ACCENT;
  end else begin
    FSeguranca.Caption := 'PARADA REMOTA NÃO CONFIRMADA / saída virtual zerada ao encerrar. '+S.Detalhe; FSeguranca.Font.Color := WARNING;
  end;
  FSeguranca.AutoSize := False; FSeguranca.Height := 34; FSeguranca.WordWrap := True;
  if S.CaminhoCSV <> '' then begin FArquivo.Caption := 'CSV: '+S.CaminhoCSV; FArquivo.Hint := S.CaminhoCSV; FArquivo.ShowHint := True; end
  else FArquivo.Caption := 'CSV: nenhuma sessão registrada';
  if S.PossuiAmostra then begin
    V[0]:=S.Amostra.Referencia; V[1]:=S.Amostra.Velocidade; V[2]:=S.Amostra.Erro; V[3]:=S.CicloAtivoVirtual;
    V[4]:=S.Amostra.Corrente; V[5]:=S.Amostra.Torque; V[6]:=S.Amostra.Carga;
    V[7]:=S.Amostra.PeriodoCicloMs; V[8]:=S.Amostra.VariacaoMs; V[9]:=S.Amostra.TempoReal;
    for I := 0 to 9 do begin
      if I in [4,5,6] then FValores[I].Caption := Format('%.4f',[V[I]],FormatoDecimal)
      else FValores[I].Caption := Format('%.2f',[V[I]],FormatoDecimal);
    end;
    FValores[11].Caption := Format('%.2f',[S.Amostra.IdadeMedicaoMs],FormatoDecimal);
  end else begin for I := 0 to 11 do FValores[I].Caption := 'N/D'; end;
  if S.Estado = etExecutando then FValores[10].Caption := 'EM EXECUÇÃO'
  else if S.ParadaConfirmada then FValores[10].Caption := 'PARADO'
  else FValores[10].Caption := 'DESCONHECIDO';
  M := S.Resumo;
  FValoresMetricas[0].Caption := 'Tempo de subida / s: '+TextoMetrica(M.TempoSubida);
  FValoresMetricas[1].Caption := 'Acomodação +/-2% / s: '+TextoMetrica(M.TempoAcomodacao);
  FValoresMetricas[2].Caption := 'Sobressinal / %: '+TextoMetrica(M.SobressinalPct);
  FValoresMetricas[3].Caption := 'Erro em regime / RPM: '+TextoMetrica(M.ErroRegime);
  if M.Amostras > 0 then begin
    FValoresMetricas[4].Caption := Format('RMSE / RPM: %.3f',[M.RMSE],FormatoDecimal);
    FValoresMetricas[5].Caption := Format('Período médio / ms: %.3f',[M.PeriodoMedioMs],FormatoDecimal);
    FValoresMetricas[6].Caption := Format('Período máximo / ms: %.3f',[M.PeriodoMaximoMs],FormatoDecimal);
    FValoresMetricas[7].Caption := Format('RMS da variação / ms: %.3f',[M.RMSVariacaoMs],FormatoDecimal);
    FValoresMetricas[8].Caption := 'Prazos perdidos: '+IntToStr(M.PrazosPerdidos);
  end else for I := 4 to 8 do FValoresMetricas[I].Caption := Copy(FValoresMetricas[I].Caption,1,Pos(':',FValoresMetricas[I].Caption))+' N/D';
end;
procedure TFormularioPrincipal.Atualizar(Sender: TObject);
var S: TInstantaneoTrabalhador; Amostras: TVetorAmostras; Eventos: TStringList; I: Integer;
begin
  Eventos := TStringList.Create;
  try
    FTrabalhador.Repositorio.Extrair(Amostras,Eventos,S);
    if S.Sessao <> FSessao then begin FSessao := S.Sessao; LimparGraficos(nil); end;
    AdicionarAmostras(Amostras);
    FRegistro.Lines.BeginUpdate;
    try
      for I := 0 to Eventos.Count-1 do FRegistro.Lines.Add(Eventos[I]);
      while FRegistro.Lines.Count > 500 do FRegistro.Lines.Delete(0);
    finally FRegistro.Lines.EndUpdate; end;
    Exibir(S);
    if FFechando and FTrabalhador.Finished then begin FTemporizador.Enabled := False; Close; end;
  finally Eventos.Free; end;
end;
procedure TFormularioPrincipal.ConsultarFechamento(Sender: TObject; var CanClose: Boolean);
var S: TInstantaneoTrabalhador;
begin
  CanClose := (FTrabalhador = nil) or FTrabalhador.Finished;
  if CanClose and (FTrabalhador <> nil) and not FAvisoExibido then begin
    S := FTrabalhador.Repositorio.Ler;
    if S.ConectouAlgumaVez and not S.ParadaConfirmada then begin
      FAvisoExibido := True;
      MessageDlg('Parada remota não confirmada',
        'A saída virtual está zerada, mas a parada remota não pôde ser confirmada. '+
        'A proteção por ausência de medição do ESP32 é a alternativa. '+S.Detalhe,mtWarning,[mbOK],0);
    end;
  end;
  if not CanClose and not FFechando then begin
    FFechando := True; FTrabalhador.SolicitarSaida;
    AdicionarEvento('Fechamento solicitado. Aguardando a confirmação de parada e a liberação dos recursos.');
  end;
end;
procedure TFormularioPrincipal.DestruirFormulario(Sender: TObject);
begin if FTemporizador <> nil then FTemporizador.Enabled := False; FTrabalhador.Free; end;
function TFormularioPrincipal.InstantaneoAtual: TInstantaneoTrabalhador;
begin Result := FTrabalhador.Repositorio.Ler; end;
function TFormularioPrincipal.QuantidadePontosGrafico(Index: Integer): Integer;
begin
  if (Index < 0) or (Index > 4) then raise EErroHIL.Create('Índice de série do gráfico inválido.');
  Result := FSeries[Index].Count;
end;
end.
