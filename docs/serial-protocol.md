# Protocolo serial 0.5.0

## Transporte

ESP32 original, UART0: GPIO1 TX, GPIO3 RX, 115200 baud, 8 bits, sem paridade,
um bit de parada e nenhum controle de fluxo. Porta de teste: COM11.
São linhas ASCII maiúsculas, sensíveis a caixa, terminadas por LF.
CRLF também é aceito; somente o CR imediatamente antes de LF é removido.

O limite continua **64 bytes por comando**, sem os terminadores. Linhas maiores
são descartadas até LF e produzem uma única ERRO:COMANDO_MUITO_LONGO.
Fragmentos são conservados entre leituras e várias linhas podem chegar juntas.
A memória RX tem 1024 bytes; o emissor deve esperar a resposta. Não se garante
entrega após transbordamento. Não há eco, mensagem periódica, prompt ou saída
espontânea. A ROM pode imprimir ao reiniciar; descarte a saída inicial.

## Comandos

| Comando | Resposta |
| --- | --- |
| TESTAR | PRONTO |
| VERSAO | VERSAO:0.5.0 |
| INICIAR | OK:INICIAR ou ERRO:MEDICAO_EXPIRADA |
| PARAR | OK:PARAR |
| DEFINIR_RPM:1500 | OK:1500 |
| ESTADO | ESTADO:EM_EXECUCAO,1500 ou ESTADO:PARADO,1500 |
| AJUDA | COMANDOS: seguido da lista |
| DEFINIR_PID:0.08,0.12,0.005 | OK:DEFINIR_PID |
| LER_PID | PID:0.0799999982,0.119999997,0.00499999989 |
| MEDICAO:1000 | OK:MEDICAO:1000 |
| LER_SAIDA | SAIDA:40.000 |
| REINICIAR_PID | OK:REINICIAR_PID |
| TELEMETRIA | TELEMETRIA:EM_EXECUCAO,1500,1000,40.000 |
| CRC16:123456789 | CRC16:4B37, usando Xtensa |
| CRC16_C:123456789 | CRC16_C:4B37 |
| CRC16_XTENSA:123456789 | CRC16_XTENSA:4B37 |
| CRC16_TESTAR | início e resultado do autoteste |
| CRC16_DESEMPENHO | início, quatro tamanhos e fim; somente parado |

RPM admite apenas algarismos decimais entre 0 e 3000, incluindo zeros à esquerda.
Sinais, espaços, frações, notação exponencial e transbordamento são rejeitados:
ERRO:RPM_INVALIDO ou ERRO:MEDICAO_INVALIDA. Ganhos são não negativos, finitos e
representáveis em float; aceitam expoente decimal, mas não espaços, hexadecimal,
sinal na mantissa, NaN ou infinito. Ganhos inválidos produzem ERRO:PID_INVALIDO.
Comandos desconhecidos, vazios ou com controles internos produzem
ERRO:COMANDO_DESCONHECIDO. Entradas inválidas não alteram o estado.

Ganhos são emitidos com nove algarismos significativos; compare numericamente.
A saída tem três casas decimais e está em 0.000–100.000. A telemetria é uma
leitura atômica de estado, referência, última medição e saída. Uma medição
antiga pode continuar aparecendo após a expiração.

## Estado e segurança

Após reiniciar: PARADO, referência/saída zero e nenhuma medição válida.
INICIAR exige medição com menos de 500 ms e limpa o histórico ao ativar.
Repetir INICIAR já ativo preserva o histórico. PARAR é idempotente, zera saída
e histórico e preserva a referência. DEFINIR_PID limpa histórico/saída,
preservando a habilitação. REINICIAR_PID desativa, preservando ganhos,
referência e última medição.

Uma medição inválida não renova o prazo. Após expiração, a saída é zero,
o controle é desativado e uma medição tardia não recupera a execução:
é necessário um novo INICIAR. O computador mantém o limite adicional de 400 ms.
O período nominal da tarefa PID permanece 20 ms.

## CRC e respostas de segundo plano

O CRC usa somente o texto ASCII imprimível depois dos dois-pontos, não
decodifica hexadecimal implicitamente e não protege os demais comandos.
Texto vazio retorna FFFF. Controles e bytes não ASCII são rejeitados.
O CR do CRLF não participa do CRC. O texto cabe no limite total de 64 bytes.

~~~text
CRC16_TESTAR:INICIO
CRC16_TESTAR:APROVADO,VETORES=336,IMPLEMENTACOES=2,FALHAS=0,RESUMO=ABA20F99
CRC16_DESEMPENHO:INICIO,ITERACOES=1000,NUCLEO=0
~~~

O autoteste pode retornar FALHOU. O desempenho retorna TAMANHO, MEDIA_C,
MEDIANA_C, MEDIA_XTENSA, MEDIANA_XTENSA, CICLOS_BYTE_C, CICLOS_BYTE_XTENSA,
MEDIANA_CICLOS_BYTE_C, MEDIANA_CICLOS_BYTE_XTENSA, RAZAO e RAZAO_MEDIANAS.
Termina em CRC16_DESEMPENHO:FIM,NUCLEO=0,ITERACOES=1000 ou informa ERRO.
Durante o trabalho CRC, um novo início recebe ERRO:CRC16_OCUPADO.
Com o PID ativo, o trabalho recebe ERRO:CONTROLADOR_EM_EXECUCAO.
Essas linhas podem intercalar respostas normais e devem ser identificadas pelo prefixo.

## Migração

Os comandos ingleses da versão 0.4.0 foram substituídos, não mantidos como aliases:
PING/PONG → TESTAR/PRONTO; VERSION → VERSAO; START/STOP → INICIAR/PARAR;
SET_RPM/STATUS/HELP → DEFINIR_RPM/ESTADO/AJUDA; SET_PID/GET_PID → DEFINIR_PID/LER_PID;
FEEDBACK/GET_OUTPUT → MEDICAO/LER_SAIDA; RESET_PID/TELEMETRY → REINICIAR_PID/TELEMETRIA;
CRC16_ASM/CRC16_TEST/CRC16_BENCH → CRC16_XTENSA/CRC16_TESTAR/CRC16_DESEMPENHO.
Atualize firmware, DLL, supervisório e scripts em conjunto.
