# Diagnóstico e otimização da latência serial

Este documento preserva as medições da etapa 7.3.1, com firmware 0.4.0,
DLL 0.1.0, ESP32-D0WD-V3, CH9102, COM11 e 115200 baud. Os comandos e nomes
dos arquivos originais permanecem identificados como históricos. A versão
atual 0.5.0 utiliza comandos/cabeçalhos em português; não se atribuem os
resultados históricos à nova versão.

## Diagnóstico comprovado

O driver ESP-IDF 6.0.2 repete a leitura até obter o comprimento pedido ou
expirar uma espera da memória circular. A tarefa serial pedia 128 bytes
com prazo de 100 ms. Um comando curto já recebido não era interpretado
até a próxima espera terminar. A tarefa não tinha outra pausa de 100 ms.

Pascal e Python mediram aproximadamente 100 ms em seis comandos. A sonda de
5 bytes mediu primeira resposta média de 99,522 ms; com 64 bytes, 107,213 ms;
com 128 bytes, 18,222 ms; com 256 bytes, 27,154 ms. Uma rajada maior que
preenche a leitura respondia antes, confirmando a causa junto ao código
do driver. Rajadas incluem serialização e transmissão, não equivalem à
latência de uma transação individual.

O transporte Pascal já usava E/S sobreposta, os cinco COMMTIMEOUTS zerados,
ReadFile solicitando bytes disponíveis ou apenas um byte e retorno ao LF.
O prazo é do evento; uma fatia de 50 ms não é atraso obrigatório. Só havia
pausa de 1 ms após leitura vazia excepcional. PurgeComm era usado na abertura
e sincronização explícita, nunca por transação. SetupComm: 4096 bytes;
RX do firmware: 1024; transmissão sem memória de software adicional.
Não foi demonstrada necessidade de mudar o transporte ou o driver global.

A correção bloqueia por um byte e drena até 127 já disponíveis sem nova espera.
O analisador limitado de LF/CRLF, descarte de linha longa e ASCII permanece.
Erro inesperado recebe recuo de um tick, sem laço ocupado. Prioridades continuam
PID 6, serial 5 e trabalhador CRC 2. Não houve alteração de ganhos, período
PID, proteção de 500 ms ou limite de 400 ms do computador.

## Método e medições seriais

QueryPerformanceCounter/Frequency nas duas linguagens, 100 trocas sequenciais
por comando, cinco aquecimentos excluídos e controlador parado. Tempo do início
da escrita até LF completo; escrita/recepção separadas no CSV. O arquivo é
gravado depois da medição. Média aritmética, mediana usual e percentis de posto
mais próximo. Quantidade, erros e expirações são contabilizados separadamente.
Troca incerta interrompe sem reconexão/reenvio. Saídas existentes são recusadas.

Todos os valores abaixo são milissegundos; cada linha tem 100 sucessos,
zero erros e zero expirações. Os nomes entre parênteses são comandos da época.

| Linguagem/etapa | Comando | Média | Mediana | p95 | p99 | Mín | Máx |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Pascal antes | TESTAR (PING) | 99,968 | 99,977 | 100,295 | 100,337 | 98,970 | 101,517 |
| Pascal antes | VERSAO | 99,963 | 99,974 | 100,205 | 100,273 | 99,528 | 100,295 |
| Pascal antes | ESTADO | 99,952 | 99,978 | 100,313 | 100,391 | 98,204 | 100,420 |
| Pascal antes | MEDICAO | 99,959 | 99,971 | 100,222 | 100,327 | 99,593 | 100,359 |
| Pascal antes | LER_SAIDA | 99,965 | 99,981 | 100,306 | 100,417 | 99,423 | 100,457 |
| Pascal antes | TELEMETRIA | 99,957 | 99,946 | 100,299 | 100,400 | 99,509 | 100,413 |
| Pascal depois | TESTAR | 2,262 | 2,285 | 2,391 | 2,425 | 2,099 | 2,496 |
| Pascal depois | VERSAO | 3,350 | 3,339 | 3,546 | 3,603 | 3,128 | 3,625 |
| Pascal depois | ESTADO | 3,565 | 3,561 | 3,767 | 3,826 | 3,380 | 3,901 |
| Pascal depois | MEDICAO | 3,568 | 3,540 | 3,742 | 3,802 | 3,384 | 3,856 |
| Pascal depois | LER_SAIDA | 3,435 | 3,387 | 3,695 | 3,765 | 3,257 | 3,802 |
| Pascal depois | TELEMETRIA | 4,741 | 4,722 | 4,984 | 5,073 | 4,498 | 5,097 |
| Python antes | TESTAR | 99,948 | 99,962 | 100,408 | 100,541 | 99,188 | 101,158 |
| Python antes | VERSAO | 99,954 | 99,942 | 100,644 | 100,873 | 98,247 | 101,006 |
| Python antes | ESTADO | 99,954 | 99,980 | 100,752 | 100,919 | 98,879 | 101,005 |
| Python antes | MEDICAO | 99,957 | 100,002 | 100,647 | 100,950 | 98,811 | 101,186 |
| Python antes | LER_SAIDA | 99,959 | 99,972 | 100,591 | 100,736 | 98,925 | 100,837 |
| Python antes | TELEMETRIA | 99,972 | 99,985 | 101,188 | 101,279 | 98,519 | 101,289 |
| Python depois | TESTAR | 2,379 | 2,388 | 2,521 | 2,630 | 2,179 | 2,743 |
| Python depois | VERSAO | 3,607 | 3,585 | 3,863 | 4,023 | 3,338 | 4,065 |
| Python depois | ESTADO | 3,827 | 3,832 | 4,088 | 4,202 | 3,492 | 4,257 |
| Python depois | MEDICAO | 3,644 | 3,629 | 3,798 | 3,869 | 3,529 | 3,917 |
| Python depois | LER_SAIDA | 3,526 | 3,522 | 3,611 | 3,718 | 3,446 | 3,723 |
| Python depois | TELEMETRIA | 4,932 | 4,912 | 5,076 | 5,161 | 4,805 | 5,220 |

Uma repetição Python adicional mediu TELEMETRIA média 5,136, mediana 5,134,
p95 5,443, p99 5,554, mínimo 4,853 e máximo 5,642 ms. As demais médias foram
2,319 / 3,440 / 3,872 / 3,772 / 3,705 ms. Todos os 600 casos dessa repetição
passaram, sem erros/expirações. Assim, a meta de média abaixo de 5 ms foi
atingida na comparação principal, mas não é consistentemente garantida.
O p95 permaneceu abaixo de 10 ms. Foram 3000 transações nos cinco conjuntos.

A sonda corrigida mediu médias até a primeira resposta de 2,197 / 12,447 /
16,465 / 17,240 ms para 5/64/128/256 bytes. A versão atual dos comandos é mais
longa; sondas novas precisam recalcular as rajadas, sem reutilizar essas medidas.

## Segundo atraso: temporizador

Após corrigir a UART, um ensaio de 500 RPM ainda teve média 31,078 ms, trabalho
9,605 ms e atraso médio de despertar 11,078 ms; 483/483 ciclos atrasaram.
O arquivo intermediário foi preservado. O temporizador foi então alterado
para um objeto de alta resolução local ao processo, com alternativa legada,
sem timeBeginPeriod, mudança global de resolução ou espera ocupada.

Em 100 esperas independentes de 20 ms por modo:

| Temporizador | Média | Mediana | p95 | p99 | Mín | Máx |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Legado | 30,971 | 31,087 | 31,733 | 32,066 | 24,250 | 34,678 |
| Alta resolução | 20,451 | 20,285 | 20,753 | 25,770 | 20,042 | 25,885 |

A criação de alta resolução funcionou, mas ainda houve eventos fora do padrão.
Não há garantia de escalonamento determinístico. A fronteira é relativa à
anterior, limitada pelo final da sessão; atraso acima de 1 ms conta uma perda.

## HIL repetido e limitações

| RPM | Média anterior ms | Média/mín/máx corrigidos ms | Atrasos antes → depois | RMSE antes → depois |
| --- | ---: | --- | --- | --- |
| 500 | 200,017 | 20,326 / 19,412 / 20,953 | 75/75 → 0/738 | 246,791 → 41,457 |
| 1000 | 200,012 | 20,326 / 18,168 / 20,788 | 75/75 → 0/738 | 416,829 → 77,907 |
| 1500 | 200,151 | 20,326 / 12,615 / 20,952 | 75/75 → 0/738 | 517,560 → 129,333 |

Acomodação ±2%: 1,465 / 1,344 / 1,772 s. Subida: 0,488 / 0,489 / 0,672 s.
Sobressinal: 0,00953 / 0,00509 / 0,00202%. Erro em regime: 0,376 / 0,438 /
0,437 RPM. Janelas máximas de medição: 32,143 / 32,863 / 31,926 ms.
Todos os ensaios confirmaram parada e saída zero. Os mínimos curtos são
o último ciclo limitado pelo fim da duração; afetam a variação absoluta,
mas o contador mede apenas atraso positivo.

Foram ensaios únicos de 15 s, carga zero e ganhos originais. Não constituem
aprovação de sintonia, estudo de robustez ou garantia sob outra carga do Windows.
Nenhum período nominal mais lento foi necessário nesses três casos; hosts com
temporizador legado precisam ser medidos novamente. Contribuições individuais
da ponte USB, empacotamento, interrupções UART e escalonamento não foram isoladas.

## Arquivos e reprodução

Os originais estão em supervisory/build/latency-731/, com cópias e hashes.
Os nomes before/after dos CSVs pertencem ao experimento antigo e não foram
alterados. As compilações locais antes/depois foram arquivadas. O hash do
firmware anterior identifica o arquivo local, não uma leitura da Flash.
A gravação corrigida teve verificação pelo esptool.

~~~powershell
.\supervisory\build\serial_benchmark.exe --porta COM11 --quantidade 100 --saida serial_novo.csv
python tests/benchmark_serial_latency.py --porta COM11 --quantidade 100 --saida supervisory/build/serial_python_novo.csv
.\supervisory\build\benchmark_hil_clock.exe supervisory/build/relogio_novo.csv
python tests/analyze_latency_results.py
~~~

O analisador aceita cabeçalhos antigos/atuais, confere os hashes e grava
resultados-recalculados-pt.json, sem substituir os resultados históricos.
Números antes/depois só podem ser reproduzidos com as respectivas versões do
firmware; dar o nome “antes” a um arquivo novo não recria a condição antiga.

Na etapa original passaram 2338 testes Pascal/Fortran, 71 seriais, 355 HIL,
5378 Fortran, 14 Python da API, três nativos físicos e 109/688/523 respostas
seriais/PID/CRC, além da proteção física. O total PID varia com renovações.
Houve correções de literais Pascal e formato decimal antes de medir, e avisos
do ambiente Git/linker que não impediram a compilação; nenhuma confiança Git
global foi modificada. A estabilidade e a desconexão física prolongada não
foram certificadas por esses testes.
