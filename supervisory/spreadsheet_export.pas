unit spreadsheet_export;
{$mode objfpc}{$codepage utf8}{$H+}
interface
procedure ExportarPlanilha(const ArquivoCSV, ArquivoExcel: string);
implementation
uses Classes, SysUtils, Math, Windows, zipper;
const
  NS = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  REL = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  PACOTE = 'http://schemas.openxmlformats.org/package/2006/relationships';
  CABECALHO = 'tempo_s,referencia_rpm,velocidade_rpm,erro_rpm,ciclo_ativo_pct,corrente_a,torque_motor_nm,torque_carga_nm,periodo_ciclo_ms,variacao_periodo_ms,tempo_real_s,tempo_trabalho_ms,atraso_prazo_ms,prazo_perdido,medicao_rpm,idade_medicao_ms,evento';
  TITULOS: array[0..16] of string = ('Tempo simulado (s)','Referência (RPM)',
    'Velocidade (RPM)','Erro (RPM)','Saída (%)','Corrente (A)','Torque motor (N.m)',
    'Torque carga (N.m)','Período (ms)','Variação (ms)','Tempo real (s)',
    'Trabalho (ms)','Atraso (ms)','Prazo perdido','Medição (RPM)','Idade medição (ms)','Evento');
type
  TLinha = record Valores: array[0..15] of Double; Evento: string; end;
  TLinhas = array of TLinha;
function XML(const Texto: string): string;
begin
  Result := StringReplace(Texto,'&','&amp;',[rfReplaceAll]);
  Result := StringReplace(Result,'<','&lt;',[rfReplaceAll]);
  Result := StringReplace(Result,'>','&gt;',[rfReplaceAll]);
  Result := StringReplace(Result,'"','&quot;',[rfReplaceAll]);
  Result := StringReplace(Result,'''','&apos;',[rfReplaceAll]);
end;
function Numero(Valor: Double): string;
var F: TFormatSettings;
begin
  F := DefaultFormatSettings; F.DecimalSeparator := '.';
  Result := FloatToStr(Valor,F);
end;
function CelulaTexto(const Endereco, Texto: string; Estilo: Integer): string;
begin
  Result := '<c r="'+Endereco+'" s="'+IntToStr(Estilo)+'" t="inlineStr"><is><t>'+
    XML(Texto)+'</t></is></c>';
end;
function CelulaNumero(const Endereco: string; Valor: Double; Estilo: Integer): string;
begin
  Result := '<c r="'+Endereco+'" s="'+IntToStr(Estilo)+'"><v>'+Numero(Valor)+'</v></c>';
end;
function Referencia(Coluna: Integer; Quantidade: Integer): string;
begin
  Result := '''Dados''!$'+Chr(Ord('A')+Coluna)+'$2:$'+Chr(Ord('A')+Coluna)+'$'+IntToStr(Quantidade+1);
end;
function Eixo(const Dados: TLinhas; Coluna: Integer; const Tipo: string): string;
var S: TStringStream; I: Integer;
begin
  S := TStringStream.Create('');
  try
    S.WriteString('<c:'+Tipo+'><c:numRef><c:f>'+Referencia(Coluna,Length(Dados))+
      '</c:f><c:numCache><c:formatCode>0.000</c:formatCode><c:ptCount val="'+IntToStr(Length(Dados))+'"/>');
    for I := 0 to High(Dados) do S.WriteString('<c:pt idx="'+IntToStr(I)+'"><c:v>'+
      Numero(Dados[I].Valores[Coluna])+'</c:v></c:pt>');
    S.WriteString('</c:numCache></c:numRef></c:'+Tipo+'>');
    Result := S.DataString;
  finally S.Free; end;
end;
function TituloGrafico(const Texto: string): string;
begin
  Result := '<c:title><c:tx><c:rich><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr lang="pt-BR"/>'+
    '<a:t>'+XML(Texto)+'</a:t></a:r></a:p></c:rich></c:tx></c:title>';
end;
function Serie(const Dados: TLinhas; Coluna, Indice: Integer; const Cor: string): string;
begin
  Result := '<c:ser><c:idx val="'+IntToStr(Indice)+'"/><c:order val="'+IntToStr(Indice)+'"/>'+
    '<c:tx><c:v>'+XML(TITULOS[Coluna])+'</c:v></c:tx><c:spPr><a:ln w="22225">'+
    '<a:solidFill><a:srgbClr val="'+Cor+'"/></a:solidFill></a:ln></c:spPr>'+
    '<c:marker><c:symbol val="none"/></c:marker>'+Eixo(Dados,10,'xVal')+
    Eixo(Dados,Coluna,'yVal')+'<c:smooth val="0"/></c:ser>';
end;
function Grafico(const Dados: TLinhas; Indice: Integer): string;
const Colunas: array[0..3] of Integer = (2,4,5,6);
      Nomes: array[0..3] of string = ('Velocidade e referência','Saída de controle','Corrente do motor','Torque do motor');
      Unidades: array[0..3] of string = ('Velocidade (RPM)','Saída (%)','Corrente (A)','Torque (N.m)');
begin
  Result := '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'+
    '<c:chartSpace xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" '+
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><c:lang val="pt-BR"/>'+
    '<c:chart>'+TituloGrafico(Nomes[Indice])+'<c:autoTitleDeleted val="0"/>'+
    '<c:plotArea><c:layout/><c:scatterChart><c:scatterStyle val="line"/>'+
    Serie(Dados,Colunas[Indice],0,'008E9B');
  if Indice=0 then Result := Result+Serie(Dados,1,1,'E89727');
  Result := Result+'<c:axId val="1"/><c:axId val="2"/></c:scatterChart>'+
    '<c:valAx><c:axId val="1"/><c:scaling><c:orientation val="minMax"/></c:scaling>'+
    '<c:axPos val="b"/>'+TituloGrafico('Tempo real (s)')+
    '<c:numFmt formatCode="0.0" sourceLinked="0"/><c:crossAx val="2"/>'+
    '<c:crosses val="autoZero"/></c:valAx><c:valAx><c:axId val="2"/>'+
    '<c:scaling><c:orientation val="minMax"/></c:scaling><c:axPos val="l"/>'+
    '<c:majorGridlines/>'+TituloGrafico(Unidades[Indice])+
    '<c:numFmt formatCode="0.00" sourceLinked="0"/><c:crossAx val="1"/>'+
    '<c:crosses val="autoZero"/></c:valAx></c:plotArea>'+
    '<c:legend><c:legendPos val="b"/><c:layout/></c:legend><c:plotVisOnly val="1"/>'+
    '<c:dispBlanksAs val="gap"/></c:chart></c:chartSpace>';
end;
procedure ExportarPlanilha(const ArquivoCSV, ArquivoExcel: string);
var LinhasCSV, Campos: TStringList; Dados: TLinhas; I,J,N,Estilo: Integer;
    F: TFormatSettings; Z: TZipper; Fluxos: TList; Conteudo: TStringStream;
    Desenho, Relacoes, Tipos, Resumo, Ultima: string; Fluxo: THandleStream;
    Identificador, IdentificadorOrigem: THandle; Criado: Boolean; Soma, Maximo, Erro2: Double; Perdidos: Integer; Origem: THandleStream;
  procedure Parte(const Nome, Texto: string);
  var S: TStringStream;
  begin
    S := TStringStream.Create(Texto); S.Position := 0; Fluxos.Add(S);
    Z.Entries.AddFileEntry(S,Nome);
  end;
begin
  if LowerCase(ExtractFileExt(ArquivoExcel))<>'.xlsx' then
    raise Exception.Create('A planilha deve ter extensão .xlsx.');
  if SameFileName(ExpandFileName(ArquivoCSV),ExpandFileName(ArquivoExcel)) then
    raise Exception.Create('A origem e o destino devem ser diferentes.');
  LinhasCSV := TStringList.Create; Campos := TStringList.Create;
  Z := TZipper.Create; Fluxos := TList.Create; Conteudo := TStringStream.Create('');
  Criado := False;
  try
    { Validar toda a entrada antes de criar o destino. Não interpretar texto como fórmula. }
    IdentificadorOrigem := CreateFileW(PWideChar(UTF8Decode(ArquivoCSV)),GENERIC_READ,FILE_SHARE_READ,nil,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,0);
    if IdentificadorOrigem=INVALID_HANDLE_VALUE then raise Exception.Create('Não foi possível abrir o CSV de origem.');
    Origem := THandleStream.Create(IdentificadorOrigem);
    try
      if Origem.Size>64*1024*1024 then raise Exception.Create('CSV excede o limite de 64 MB.');
      LinhasCSV.LoadFromStream(Origem);
    finally Origem.Free; CloseHandle(IdentificadorOrigem); end;
    if (LinhasCSV.Count<2) or (LinhasCSV[0]<>CABECALHO) then
      raise Exception.Create('CSV sem amostras ou com cabeçalho incompatível.');
    N := LinhasCSV.Count-1;
    if N>100000 then raise Exception.Create('Limite de 100000 registros excedido.');
    SetLength(Dados,N);
    F := DefaultFormatSettings; F.DecimalSeparator := '.';
    Campos.StrictDelimiter := True; Campos.Delimiter := ','; Campos.QuoteChar := '"';
    Soma := 0; Maximo := 0; Erro2 := 0; Perdidos := 0;
    for I := 0 to N-1 do begin
      Campos.DelimitedText := LinhasCSV[I+1];
      if Campos.Count<>17 then raise Exception.CreateFmt('Quantidade de colunas inválida na linha %d.',[I+2]);
      for J := 0 to 15 do
        if not TryStrToFloat(Campos[J],Dados[I].Valores[J],F) or
          IsNan(Dados[I].Valores[J]) or IsInfinite(Dados[I].Valores[J]) then
          raise Exception.CreateFmt('Número inválido na linha %d, coluna %d.',[I+2,J+1]);
      Dados[I].Evento := Campos[16];
      if (Campos[16]<>'amostra') and (Campos[16]<>'parado') and (Campos[16]<>'falha') then
        raise Exception.CreateFmt('Evento inválido na linha %d.',[I+2]);
      if (Dados[I].Valores[13]<>0) and (Dados[I].Valores[13]<>1) then
        raise Exception.CreateFmt('Indicador de prazo inválido na linha %d.',[I+2]);
      if (I>0) and (Dados[I].Valores[10]<Dados[I-1].Valores[10]) then
        raise Exception.Create('Tempo real fora de ordem.');
      Soma := Soma+Dados[I].Valores[8]; Maximo := Math.Max(Maximo,Dados[I].Valores[8]);
      Erro2 := Erro2+Sqr(Dados[I].Valores[3]); Inc(Perdidos,Integer(Round(Dados[I].Valores[13])));
      if IsInfinite(Soma) or IsInfinite(Erro2) then raise Exception.Create('Valores excedem a capacidade do resumo.');
    end;
    Ultima := IntToStr(N+1);
    Parte('_rels/.rels','<Relationships xmlns="'+PACOTE+'"><Relationship Id="rId1" Type="'+REL+'/officeDocument" Target="xl/workbook.xml"/></Relationships>');
    Parte('xl/workbook.xml','<workbook xmlns="'+NS+'" xmlns:r="'+REL+'"><sheets>'+
      '<sheet name="Resumo" sheetId="1" r:id="rId1"/><sheet name="Dados" sheetId="2" r:id="rId2"/></sheets></workbook>');
    Parte('xl/_rels/workbook.xml.rels','<Relationships xmlns="'+PACOTE+'">'+
      '<Relationship Id="rId1" Type="'+REL+'/worksheet" Target="worksheets/sheet1.xml"/>'+
      '<Relationship Id="rId2" Type="'+REL+'/worksheet" Target="worksheets/sheet2.xml"/>'+
      '<Relationship Id="rId3" Type="'+REL+'/styles" Target="styles.xml"/></Relationships>');
    Parte('xl/styles.xml','<styleSheet xmlns="'+NS+'"><numFmts count="1"><numFmt numFmtId="164" formatCode="0.000"/></numFmts>'+
      '<fonts count="3"><font><sz val="11"/><name val="Calibri"/></font><font><b/><color rgb="FFFFFFFF"/><sz val="11"/><name val="Calibri"/></font>'+
      '<font><b/><sz val="18"/><color rgb="FF17365D"/><name val="Calibri"/></font></fonts>'+
      '<fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>'+
      '<fill><patternFill patternType="solid"><fgColor rgb="FF17365D"/><bgColor indexed="64"/></patternFill></fill></fills>'+
      '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'+
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'+
      '<cellXfs count="5"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'+
      '<xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyAlignment="1"><alignment wrapText="1" vertical="center"/></xf>'+
      '<xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>'+
      '<xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0"/>'+
      '<xf numFmtId="1" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/></cellXfs>'+
      '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>'+
      '<tableStyles count="0" defaultTableStyle="TableStyleMedium2" defaultPivotStyle="PivotStyleLight16"/></styleSheet>');
    Conteudo.WriteString('<worksheet xmlns="'+NS+'" xmlns:r="'+REL+'"><dimension ref="A1:Q'+Ultima+'"/>'+
      '<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>'+
      '<cols><col min="1" max="17" width="20" customWidth="1"/></cols><sheetData><row r="1" ht="36" customHeight="1">');
    for J := 0 to 16 do Conteudo.WriteString(CelulaTexto(Chr(65+J)+'1',TITULOS[J],1));
    Conteudo.WriteString('</row>');
    for I := 0 to N-1 do begin
      Conteudo.WriteString('<row r="'+IntToStr(I+2)+'">');
      for J := 0 to 15 do begin
        Estilo := 2; if J in [13,14] then Estilo := 4;
        Conteudo.WriteString(CelulaNumero(Chr(65+J)+IntToStr(I+2),Dados[I].Valores[J],Estilo));
      end;
      Conteudo.WriteString(CelulaTexto('Q'+IntToStr(I+2),Dados[I].Evento,0)+'</row>');
    end;
    Conteudo.WriteString('</sheetData><tableParts count="1"><tablePart r:id="rId1"/></tableParts></worksheet>');
    Parte('xl/worksheets/sheet2.xml',Conteudo.DataString);
    Parte('xl/worksheets/_rels/sheet2.xml.rels','<Relationships xmlns="'+PACOTE+'"><Relationship Id="rId1" Type="'+REL+'/table" Target="../tables/table1.xml"/></Relationships>');
    Conteudo.Size := 0; Conteudo.Position := 0;
    Conteudo.WriteString('<table xmlns="'+NS+'" id="1" name="DadosMotor" displayName="DadosMotor" ref="A1:Q'+Ultima+'" totalsRowShown="0">'+
      '<autoFilter ref="A1:Q'+Ultima+'"/><tableColumns count="17">');
    for J := 0 to 16 do Conteudo.WriteString('<tableColumn id="'+IntToStr(J+1)+'" name="'+XML(TITULOS[J])+'"/>');
    Conteudo.WriteString('</tableColumns><tableStyleInfo name="TableStyleMedium2" showFirstColumn="0" showLastColumn="0" showRowStripes="1" showColumnStripes="0"/></table>');
    Parte('xl/tables/table1.xml',Conteudo.DataString);
    Resumo := '<worksheet xmlns="'+NS+'" xmlns:r="'+REL+'"><sheetViews><sheetView workbookViewId="0" showGridLines="0"/></sheetViews>'+
      '<cols><col min="1" max="1" width="30" customWidth="1"/><col min="2" max="16" width="12" customWidth="1"/></cols><sheetData>'+
      '<row r="1" ht="32" customHeight="1">'+CelulaTexto('A1','Simulador Industrial de Controle de Motores',3)+'</row>'+
      '<row r="3">'+CelulaTexto('A3','Arquivo de origem',1)+CelulaTexto('B3',ExtractFileName(ArquivoCSV),0)+'</row>'+
      '<row r="4">'+CelulaTexto('A4','Registros exportados',1)+CelulaNumero('B4',N,4)+'</row>'+
      '<row r="5">'+CelulaTexto('A5','Tempo real final (s)',1)+CelulaNumero('B5',Dados[N-1].Valores[10],2)+'</row>'+
      '<row r="6">'+CelulaTexto('A6','Período médio (ms)',1)+CelulaNumero('B6',Soma/N,2)+'</row>'+
      '<row r="7">'+CelulaTexto('A7','Período máximo (ms)',1)+CelulaNumero('B7',Maximo,2)+'</row>'+
      '<row r="8">'+CelulaTexto('A8','Registros com prazo perdido',1)+CelulaNumero('B8',Perdidos,4)+'</row>'+
      '<row r="9">'+CelulaTexto('A9','RMSE de velocidade (RPM)',1)+CelulaNumero('B9',Sqrt(Erro2/N),2)+'</row>'+
      '<row r="11">'+CelulaTexto('A11','Resumo e gráficos incluem todos os registros do CSV, inclusive parada e falha.',0)+'</row>'+
      '</sheetData><mergeCells count="2"><mergeCell ref="A1:P1"/><mergeCell ref="A11:P11"/></mergeCells><drawing r:id="rId1"/></worksheet>';
    Parte('xl/worksheets/sheet1.xml',Resumo);
    Parte('xl/worksheets/_rels/sheet1.xml.rels','<Relationships xmlns="'+PACOTE+'"><Relationship Id="rId1" Type="'+REL+'/drawing" Target="../drawings/drawing1.xml"/></Relationships>');
    Desenho := '<xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">';
    Relacoes := '<Relationships xmlns="'+PACOTE+'">';
    Tipos := '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'+
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'+
      '<Default Extension="xml" ContentType="application/xml"/>'+
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'+
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'+
      '<Override PartName="/xl/tables/table1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.table+xml"/>'+
      '<Override PartName="/xl/drawings/drawing1.xml" ContentType="application/vnd.openxmlformats-officedocument.drawing+xml"/>';
    for I := 0 to 3 do begin
      Parte('xl/charts/chart'+IntToStr(I+1)+'.xml',Grafico(Dados,I));
      Tipos := Tipos+'<Override PartName="/xl/charts/chart'+IntToStr(I+1)+'.xml" ContentType="application/vnd.openxmlformats-officedocument.drawingml.chart+xml"/>';
      Relacoes := Relacoes+'<Relationship Id="rId'+IntToStr(I+1)+'" Type="'+REL+'/chart" Target="../charts/chart'+IntToStr(I+1)+'.xml"/>';
      J := (I mod 2)*8;
      Desenho := Desenho+'<xdr:twoCellAnchor><xdr:from><xdr:col>'+IntToStr(J)+'</xdr:col><xdr:colOff>0</xdr:colOff>'+
        '<xdr:row>'+IntToStr(12+(I div 2)*17)+'</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from>'+
        '<xdr:to><xdr:col>'+IntToStr(J+8)+'</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>'+IntToStr(29+(I div 2)*17)+'</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:to>'+
        '<xdr:graphicFrame macro=""><xdr:nvGraphicFramePr><xdr:cNvPr id="'+IntToStr(I+1)+'" name="Grafico'+IntToStr(I+1)+'"/><xdr:cNvGraphicFramePr/></xdr:nvGraphicFramePr>'+
        '<xdr:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/></xdr:xfrm>'+
        '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/chart">'+
        '<c:chart xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" xmlns:r="'+REL+'" r:id="rId'+IntToStr(I+1)+'"/>'+
        '</a:graphicData></a:graphic></xdr:graphicFrame><xdr:clientData/></xdr:twoCellAnchor>';
    end;
    Parte('xl/drawings/drawing1.xml',Desenho+'</xdr:wsDr>');
    Parte('xl/drawings/_rels/drawing1.xml.rels',Relacoes+'</Relationships>');
    for I := 1 to 2 do Tipos := Tipos+'<Override PartName="/xl/worksheets/sheet'+IntToStr(I)+'.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>';
    Parte('[Content_Types].xml',Tipos+'</Types>');
    { Criar exclusivamente: nunca sobrescrever um CSV ou relatório existente. }
    Identificador := CreateFileW(PWideChar(UTF8Decode(ArquivoExcel)),GENERIC_READ or GENERIC_WRITE,0,nil,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,0);
    if Identificador=INVALID_HANDLE_VALUE then
      raise Exception.Create('Não foi possível criar a planilha. Escolha um nome novo. '+SysErrorMessage(GetLastError));
    Criado := True; Fluxo := THandleStream.Create(Identificador);
    try Z.SaveToStream(Fluxo);
    finally Fluxo.Free; CloseHandle(Identificador); end;
    Criado := False;
  finally
    if Criado then Windows.DeleteFileW(PWideChar(UTF8Decode(ArquivoExcel)));
    Z.Free;
    for I := 0 to Fluxos.Count-1 do TObject(Fluxos[I]).Free;
    Fluxos.Free; Conteudo.Free; Campos.Free; LinhasCSV.Free;
  end;
end;
end.
