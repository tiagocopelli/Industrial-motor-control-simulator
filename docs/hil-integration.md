# Integração com hardware na malha

O PID C executa no ESP32; Fortran calcula a planta virtual; Pascal coordena
a troca serial e o tempo realmente decorrido. O CRC Xtensa é usado no diagnóstico
inicial, não como proteção integral de cada mensagem. As versões atuais são
firmware 0.5.0, DLL 0.2.0 e protocolo em português.

## Arquitetura e inicialização

~~~text
GUI/console Pascal -> TControladorHIL -> TSessaoProtocolo -> ESP32/PID
                           |
                           +-> TBibliotecaMotor -> Fortran/RK4
                           +-> relógio monotônico -> tempo real decorrido
                           +-> TRegistradorDados / TMetricasExecucao
~~~

A inicialização carrega/verifica/inicializa a DLL, abre o CSV, conecta a serial,
aguarda a inicialização do dispositivo e descarta a saída inicial uma única vez.
Confere TESTAR, VERSAO e CRC16:123456789; solicita PARAR e confirma estado parado.
Define referência e ganhos, envia MEDICAO:0, solicita INICIAR, renova a medição
e confirma EM_EXECUCAO. Só então inicia o relógio da sessão.
Não se ignora uma linha inesperada para fazer a troca parecer bem-sucedida.

O coordenador pode possuir suas dependências, como no console, ou recebê-las
de um trabalhador. ManterRecursos é falso por padrão; a GUI usa verdadeiro para
reter uma conexão ociosa saudável. As funções AoAmostrar, AoAtualizar e
AoVerificarCancelamento permitem instantâneos, comandos externos e cancelamento
sem acessar LCL. A interface é documentada em [supervisory-gui.md](supervisory-gui.md).

## Tempo e aplicação da saída

QueryPerformanceCounter fornece o tempo monotônico. Um temporizador aguardável
de alta resolução, quando suportado, bloqueia a tarefa sem espera ocupada.
Há alternativa legada. Não se altera a resolução global nem o driver Windows.
O período de comunicação é configurável entre 20 e 200 ms; a tarefa PID
embarcada permanece em 20 ms. Depois de atraso, não há rajada de ciclos fictícios.

Cada ciclo avança a planta usando a última saída observada, aplica eventos,
envia medição, confere TELEMETRIA e avança pelo tempo efetivamente transcorrido
durante a comunicação. Uma saída recém-recebida vale apenas para os intervalos
seguintes, nunca retroativamente. Depois aguarda o restante do período e registra
a amostra. A planta continua usando os subpassos RK4 de no máximo 1 ms.

Referência e carga podem mudar pela fila da GUI ou por eventos de console.
A referência recebe uma medição extra antes de DEFINIR_RPM e outra no ciclo
normal. A carga anterior continua válida até o instante de aplicação da nova.
Uma atualização externa inteira é validada antes de qualquer alteração.
RPM é arredondado para o inteiro mais próximo, mas a faixa 0–3000 é validada
antes do arredondamento. Velocidade inválida não é limitada artificialmente.

## Segurança e encerramento

O prazo por solicitação é de 10 a 150 ms, reduzido dinamicamente para caber no
limite de 400 ms desde a medição anterior. O firmware expira em 500 ms.
NaN, infinito, respostas inválidas, inconsistência de referência/medição,
desconexão, falha do modelo ou de registro bloqueiam a sessão. Não há
reconexão nem INICIAR automático para recuperar uma falha.

A saída virtual é zerada ao encerrar. Quando a comunicação permite, confirma
PARAR, SAIDA:0.000 e ESTADO:PARADO. ParadaConfirmada só é verdadeira depois
dessas verificações. Sem comunicação, a parada remota não pode ser afirmada;
a proteção embarcada é a alternativa. CSV, serial e DLL são liberados conforme
a política de propriedade. Falhas ficam bloqueadas até uma nova ação explícita.
Ctrl+C no console solicita cancelamento; não executa operações seriais no
tratador de sinal. Cancelar antes da primeira amostra também exige confirmação
de parada; falha nessa confirmação é propagada.

Isso não impede uma suspensão de processo maior que 500 ms pelo Windows.
Terminação forçada ou falha do sistema pode impedir o encerramento ordenado.
Uma carga externa pode inverter a planta; o HIL rejeita velocidade fora de
0–3000, preservando a diferença entre o modelo físico e a faixa do protocolo.

## CSV e métricas

Cabeçalho atual, com ponto decimal e vírgula como separador:

~~~text
tempo_s,referencia_rpm,velocidade_rpm,erro_rpm,ciclo_ativo_pct,corrente_a,torque_motor_nm,torque_carga_nm,periodo_ciclo_ms,variacao_periodo_ms,tempo_real_s,tempo_trabalho_ms,atraso_prazo_ms,prazo_perdido,medicao_rpm,idade_medicao_ms,evento
~~~

tempo_s acumula a integração; tempo_real_s é o relógio da sessão. O período
mede as fronteiras reais dos ciclos. Variação = período real menos nominal.
O atraso é medido contra a próxima fronteira solicitada, encurtada no final
da duração. Atraso acima de 1 ms conta um prazo perdido. A idade da medição é
a janela conservadora entre envio anterior e confirmação atual, não um
timestamp do firmware. Eventos: amostra, parado ou falha. A linha terminal
zera a saída, congela a última planta válida e não participa das métricas.

Métricas usam amostras, sem interpolação: subida entre primeiras passagens
por 10% e 90%; se ambas forem na mesma amostra, N/D. Acomodação é a primeira
amostra após a última excursão de ±2%, com pelo menos um segundo restante
dentro da faixa. Sobressinal é max(0,(pico-referência)/referência*100).
Erro em regime é a média dos 20% finais, somente se esse trecho segue a
acomodação. RMSE = raiz da média dos erros ao quadrado, por amostra.
Médias/extremos de período, RMS da variação e prazos perdidos usam os
registros reais. Referência variável torna subida, acomodação, sobressinal
e erro em regime N/D; RMSE e temporização continuam definidos.

## Executar

~~~powershell
.\supervisory\build\hil_demo.exe --porta COM11 --referencia 1500 --duracao 15 --periodo-ms 20 --saida ensaio_novo.csv
.\supervisory\build\hil_demo.exe --referencia 1000 --duracao 15 --instante-referencia 5 --degrau-rpm 1500 --saida referencia_nova.csv
.\supervisory\build\hil_demo.exe --referencia 1000 --duracao 15 --instante-carga 5 --degrau-carga 0.05 --saida carga_nova.csv
.\supervisory\build\test_hil_controller.exe --expiracao-fisica COM11
~~~

Os padrões continuam 1500 RPM, 15 s, 20 ms, carga zero e ganhos 0.08/0.12/0.005.
A duração da sessão é maior que zero e até 600 s. Caminhos relativos resolvem
ao lado do executável. As opções também incluem --dll, --prazo-ms e
--espera-inicial-ms. Escolha nomes novos para preservar os dados.

## Resultados históricos preservados

As seguintes medições pertencem às versões 0.4.0/0.1.0, antes da tradução.
Os arquivos originais não foram reescritos.

| Ensaio original | Período solicitado ms | Amostras | Média/min/máx ms | Atrasos | RMSE RPM | Sobressinal % |
| --- | ---: | ---: | --- | ---: | ---: | ---: |
| 500 RPM | 20 | 75 | 200,017 / 199,086 / 201,089 | 75 | 246,791 | 187,475 |
| 1000 RPM | 20 | 75 | 200,012 / 199,564 / 201,193 | 75 | 416,829 | 99,550 |
| 1500 RPM | 20 | 75 | 200,151 / 199,733 / 209,847 | 75 | 517,560 | 53,444 |
| 1000 → 1500 RPM | 200 | 73 | 207,139 / 200 / 402,608 | 52 | 495,740 | N/D |
| 1000 RPM, carga 0 → 0,05 | 200 | 74 | 204,204 / 200 / 215,602 | 54 | 493,960 | 102,678 |

Não houve acomodação observada nesses cinco ensaios. RMS da variação:
180,017 / 180,012 / 180,155 / 24,589 / 6,374 ms. As janelas máximas de
medição foram aproximadamente 300,454 / 300,423 / 308,275 / 318,400 / 318,514 ms.
Todos os cinco confirmaram parada. A subida a 1500 RPM foi 0,200179 s;
as amostragens de 500/1000 eram insuficientes para resolvê-la.

Um ensaio inicial de referência falhou perto de 5,09 s por esgotar o prazo,
com saída virtual zero e sem confirmação remota após fechamento do transporte.
Esse CSV permanece separado. Também houve disco cheio; o coordenador foi
restaurado, recompilado e testado. O prazo passou de 100 a 150 ms, preservando
o limite de 400 ms e a renovação antes de tráfego de configuração.

Depois da otimização UART/temporizador, os ensaios fixos de 500/1000/1500
mediram aproximadamente 20,326 ms e 0/738 atrasos por ensaio. Acomodação:
1,465 / 1,344 / 1,772 s. A etapa gráfica posterior registrou seus próprios
resultados, inclusive atrasos, em vez de reutilizar os melhores números.
Consulte [latência](serial-latency-optimization.md) e [GUI](supervisory-gui.md).

Os 355 testes HIL determinísticos usam protocolo/relógio simulados e DLL real,
cobrindo inicialização, medição, estado, cancelamento, bloqueio, expiração,
desconexão, entradas não finitas, atrasos, eventos, métricas e falha de arquivo.
Há ainda 2338 testes Pascal/Fortran e 71 do transporte. O ensaio físico de
expiração aguarda 650 ms sem medição, verifica parado/zero e rejeição de início.
Isso verifica a proteção, não estabilidade ou segurança de um motor físico.
