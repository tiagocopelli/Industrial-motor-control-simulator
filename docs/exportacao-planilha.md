# Exportação de tabela e gráficos

Após concluir ou interromper uma sessão, clique em **Exportar tabela**.
Escolha **Planilha Excel com gráficos (*.xlsx)** e um nome novo. O CSV original
continua disponível para análise e reprodução dos ensaios.

CSV contém texto e números, mas não armazena estilos, múltiplas abas ou gráficos.
Por isso a exportação formatada usa XLSX. A opção **Cópia CSV (sem formatação)**
continua disponível no mesmo diálogo.

## Conteúdo

- **Resumo**: origem, quantidade de registros, tempo final, período médio e máximo,
  registros com prazo perdido e RMSE de velocidade.
- Quatro gráficos XY com tempo real em segundos: velocidade e referência,
  saída de controle, corrente e torque.
- **Dados**: todas as 17 colunas originais, com nomes legíveis e unidades,
  tabela com filtros, linhas alternadas e cabeçalho fixo.
- Valores numéricos são gravados como números, com três casas na exibição.
  O valor armazenado preserva a precisão de Double, sem arredondamento a três casas.
- O aplicativo de planilhas adapta a exibição decimal à configuração regional.
- Todos os registros são incluídos, inclusive parada e falha. Os indicadores
  do resumo são recalculados sobre esses registros; podem diferir dos indicadores
  da interface, que usa as amostras de controle da sessão.

A exportação usa apenas Pascal e a biblioteca ZIP do Free Pascal. Não exige
Python, Excel instalado, macros, acesso à internet ou alteração do firmware.
Os gráficos possuem referências aos dados e valores em cache para leitores de XLSX.
O arquivo é uma fotografia da sessão: os indicadores do resumo são valores,
não fórmulas recalculadas após edição manual.

## Validação e limites

O exportador aceita o cabeçalho português atual, até 100000 registros e 64 MB
de CSV. Rejeita estrutura incompatível, números não finitos, eventos inválidos
e tempos fora de ordem antes de criar o destino. Não sobrescreve arquivos.
Uma falha de escrita remove o destino incompleto.

Foram executados quatro testes automatizados com cenários de entrada inválida,
arquivo existente, acentos em nomes de arquivos, uma amostra, comparação de
todos os valores, caches dos gráficos, estrutura ZIP/XML, tabela, filtros,
congelamento e relações internas. Também foi exportado um CSV real com 739
registros, lido por uma biblioteca independente, que reconheceu as duas abas,
a tabela e os quatro gráficos.

A tentativa de abertura automatizada no Excel desta máquina falhou por um erro
da integração COM (biblioteca de tipos), portanto não equivale a uma validação
visual no Excel. Essa integração não é utilizada pelo exportador.

## Reprodução

~~~powershell
powershell -NoProfile -ExecutionPolicy Bypass -File supervisory/build.ps1
python tests/test_spreadsheet_export.py
supervisory/build/test_spreadsheet_export.exe origem.csv relatorio.xlsx
~~~

O teste Python usa apenas a biblioteca padrão. O executável de teste é compilado
pelo script principal. A interface atualizada permanece em
supervisory/build/motor_supervisor.exe.
