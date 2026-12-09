unit data_logger;
{$mode objfpc}{$codepage utf8}{$H+}
interface
uses SysUtils, Math, protocol;
type
  TAmostraHIL = record
    TempoSimulado, TempoReal, Referencia, Velocidade, Erro, CicloAtivo, Corrente, Torque, Carga: Double;
    PeriodoCicloMs, VariacaoMs, TrabalhoMs, AtrasoMs, IdadeMedicaoMs: Double;
    MedicaoRPM, PrazoPerdido: Integer;
  end;
  TMetrica = record Available: Boolean; Valor: Double; end;
  TResumoHIL = record
    Amostras, PrazosPerdidos: Integer;
    Duracao, RMSE, PeriodoMedioMs, PeriodoMinimoMs, PeriodoMaximoMs, RMSVariacaoMs, MaxAbsVariacaoMs: Double;
    TempoSubida, TempoAcomodacao, SobressinalPct, ErroRegime: TMetrica;
  end;
  TRegistradorDados = class
  private
    FArquivo: TextFile;
    FAberto: Boolean;
  public
    constructor Create(const FileName: string);
    destructor Destroy; override;
    procedure EscreverAmostra(const S: TAmostraHIL; const Event: string = 'amostra');
    procedure Concluir;
  end;
  TMetricasExecucao = class
  private
    FDados: array of TAmostraHIL;
    FQuantidade: Integer;
  public
    procedure Add(const S: TAmostraHIL);
    function Resumo: TResumoHIL;
    property Count: Integer read FQuantidade;
  end;
function TextoMetrica(const M: TMetrica): string;
procedure ValidarAmostra(const S: TAmostraHIL);
implementation
procedure ValidarAmostra(const S: TAmostraHIL);
var Valores: array[0..13] of Double; I: Integer;
begin
  Valores[0] := S.TempoSimulado; Valores[1] := S.TempoReal; Valores[2] := S.Referencia;
  Valores[3] := S.Velocidade; Valores[4] := S.Erro; Valores[5] := S.CicloAtivo; Valores[6] := S.Corrente;
  Valores[7] := S.Torque; Valores[8] := S.Carga; Valores[9] := S.PeriodoCicloMs; Valores[10] := S.VariacaoMs;
  Valores[11] := S.TrabalhoMs; Valores[12] := S.AtrasoMs; Valores[13] := S.IdadeMedicaoMs;
  for I := 0 to High(Valores) do if not Finito(Valores[I]) then raise Exception.Create('Valor de telemetria não finito.');
  if (S.CicloAtivo < 0) or (S.CicloAtivo > 100) or (S.PeriodoCicloMs < 0) then raise Exception.Create('Valor de telemetria fora da faixa.');
end;
constructor TRegistradorDados.Create(const FileName: string);
begin
  inherited Create;
  AssignFile(FArquivo, FileName);
  Rewrite(FArquivo);
  FAberto := True;
  WriteLn(FArquivo, 'tempo_s,referencia_rpm,velocidade_rpm,erro_rpm,ciclo_ativo_pct,corrente_a,torque_motor_nm,' +
    'torque_carga_nm,periodo_ciclo_ms,variacao_periodo_ms,tempo_real_s,tempo_trabalho_ms,atraso_prazo_ms,' +
    'prazo_perdido,medicao_rpm,idade_medicao_ms,evento');
end;
procedure TRegistradorDados.Concluir;
begin
  if FAberto then begin FAberto := False; CloseFile(FArquivo); end;
end;
destructor TRegistradorDados.Destroy;
begin
  if FAberto then begin {$I-} CloseFile(FArquivo); {$I+} if IOResult <> 0 then ; end;
  inherited Destroy;
end;
procedure TRegistradorDados.EscreverAmostra(const S: TAmostraHIL; const Event: string);
begin
  ValidarAmostra(S);
  if not FAberto then raise Exception.Create('O registrador CSV está fechado.');
  if (Event <> 'amostra') and (Event <> 'parado') and (Event <> 'falha') then raise Exception.Create('Evento CSV inválido.');
  WriteLn(FArquivo, Format('%.12g,%.12g,%.12g,%.12g,%.12g,%.12g,%.12g,%.12g,%.12g,%.12g,' +
    '%.12g,%.12g,%.12g,%d,%d,%.12g,%s', [S.TempoSimulado, S.Referencia, S.Velocidade, S.Erro, S.CicloAtivo,
    S.Corrente, S.Torque, S.Carga, S.PeriodoCicloMs, S.VariacaoMs, S.TempoReal, S.TrabalhoMs, S.AtrasoMs,
    S.PrazoPerdido, S.MedicaoRPM, S.IdadeMedicaoMs, Event], FormatoDecimal));
end;
procedure TMetricasExecucao.Add(const S: TAmostraHIL);
begin
  ValidarAmostra(S);
  if FQuantidade >= 100000 then raise Exception.Create('Limite de amostras de telemetria excedido.');
  if (FQuantidade > 0) and (S.TempoReal <= FDados[FQuantidade - 1].TempoReal) then raise Exception.Create('Tempo de telemetria não monotônico.');
  if FQuantidade = Length(FDados) then SetLength(FDados, Min(100000, Length(FDados) + 1024));
  FDados[FQuantidade] := S;
  Inc(FQuantidade);
end;
function TMetricasExecucao.Resumo: TResumoHIL;
var I, UltimaFora, QuantidadeCauda: Integer; Ref, T10, T90, Pico, SomaErro2, SomaPeriodo, SomaVariacao2, Cauda: Double;
    Alterado: Boolean;
begin
  Result := Default(TResumoHIL);
  Result.Amostras := FQuantidade;
  if FQuantidade = 0 then Exit;
  Ref := FDados[0].Referencia; Alterado := False; T10 := -1; T90 := -1; Pico := 0;
  UltimaFora := -1; SomaErro2 := 0; SomaPeriodo := 0; SomaVariacao2 := 0;
  Result.PeriodoMinimoMs := FDados[0].PeriodoCicloMs;
  Result.Duracao := FDados[FQuantidade - 1].TempoReal;
  for I := 0 to FQuantidade - 1 do begin
    if FDados[I].Referencia <> Ref then Alterado := True;
    if (Ref > 0) and (T10 < 0) and (FDados[I].Velocidade >= 0.1 * Ref) then T10 := FDados[I].TempoReal;
    if (Ref > 0) and (T90 < 0) and (FDados[I].Velocidade >= 0.9 * Ref) then T90 := FDados[I].TempoReal;
    if FDados[I].Velocidade > Pico then Pico := FDados[I].Velocidade;
    if Abs(FDados[I].Erro) > 0.02 * Abs(Ref) then UltimaFora := I;
    SomaErro2 := SomaErro2 + Sqr(FDados[I].Erro);
    SomaPeriodo := SomaPeriodo + FDados[I].PeriodoCicloMs;
    SomaVariacao2 := SomaVariacao2 + Sqr(FDados[I].VariacaoMs);
    Result.PeriodoMinimoMs := Min(Result.PeriodoMinimoMs, FDados[I].PeriodoCicloMs);
    Result.PeriodoMaximoMs := Max(Result.PeriodoMaximoMs, FDados[I].PeriodoCicloMs);
    Result.MaxAbsVariacaoMs := Max(Result.MaxAbsVariacaoMs, Abs(FDados[I].VariacaoMs));
    Inc(Result.PrazosPerdidos, FDados[I].PrazoPerdido);
  end;
  Result.RMSE := Sqrt(SomaErro2 / FQuantidade);
  Result.PeriodoMedioMs := SomaPeriodo / FQuantidade;
  Result.RMSVariacaoMs := Sqrt(SomaVariacao2 / FQuantidade);
  if Alterado then Exit; { As métricas de resposta a um degrau único não se aplicam a uma referência variável. }
  if (Ref > 0) and (T10 >= 0) and (T90 > T10) then begin
    Result.TempoSubida.Available := True; Result.TempoSubida.Valor := T90 - T10;
  end;
  if Ref > 0 then begin
    Result.SobressinalPct.Available := True; Result.SobressinalPct.Valor := Max(0, (Pico - Ref) / Ref * 100);
  end;
  if UltimaFora < FQuantidade - 1 then begin
    if UltimaFora < 0 then Result.TempoAcomodacao.Valor := FDados[0].TempoReal
    else Result.TempoAcomodacao.Valor := FDados[UltimaFora + 1].TempoReal;
    Result.TempoAcomodacao.Available := Result.Duracao - Result.TempoAcomodacao.Valor >= 1.0;
  end;
  Cauda := Result.Duracao * 0.8; QuantidadeCauda := 0;
  if Result.TempoAcomodacao.Available and (Result.TempoAcomodacao.Valor <= Cauda) then begin
    for I := 0 to FQuantidade - 1 do if FDados[I].TempoReal >= Cauda then begin
      Result.ErroRegime.Valor := Result.ErroRegime.Valor + FDados[I].Erro; Inc(QuantidadeCauda);
    end;
    Result.ErroRegime.Available := QuantidadeCauda > 0;
    if QuantidadeCauda > 0 then Result.ErroRegime.Valor := Result.ErroRegime.Valor / QuantidadeCauda;
  end;
end;
function TextoMetrica(const M: TMetrica): string;
begin
  if M.Available then Result := FloatToStrF(M.Valor, ffGeneral, 9, 0, FormatoDecimal) else Result := 'N/D';
end;
end.
