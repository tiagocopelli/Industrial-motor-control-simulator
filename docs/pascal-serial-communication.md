# Comunicação serial nativa Pascal

TPortaSerial usa a API Windows, sem bibliotecas seriais externas. Uma única
tarefa deve possuir e serializar a instância; na GUI, é o trabalhador HIL.
COM11 e portas acima de COM9 usam o caminho de dispositivo Windows. São
aceitos números de 1 a 65535. CreateFileW abre exclusivamente com E/S sobreposta.

GetCommState, SetCommState e SetCommTimeouts configuram 115200 baud, 8N1,
nenhum controle de fluxo e DTR/RTS inativos, sem prender o ESP32 em reinício
ou gravação. SetupComm solicita filas de 4096 bytes. Não se altera o driver global.

## API e enquadramento

Abrir/Fechar controlam a porta; EstaAberta e NomePorta informam o estado.
EnviarComando valida ASCII imprimível de até 64 bytes e acrescenta LF.
LerLinha/TentarLerLinha recebem LF/CRLF. TrocarMensagem compartilha um único
prazo entre escrita e leitura. DescartarEntrada é usado na sincronização
inicial, nunca automaticamente entre transações.

Escritas parciais repetem somente os bytes restantes. Leituras fragmentadas
conservam quadros incompletos e bytes de linhas seguintes. Respostas acima de
1024 bytes e controles inválidos são descartados até LF. Uma troca com falha
fecha a conexão para não confundir resposta atrasada com o próximo comando.
Não há reconexão ou repetição automática de transmissão incerta.

## Prazos

Os cinco campos COMMTIMEOUTS ficam zerados; a espera do evento controla o prazo.
ReadFile pede os bytes disponíveis, limitados ao bloco local, ou um byte se
a fila está vazia. Não aguarda preencher um bloco maior desnecessariamente.
Uma resposta termina assim que LF chega. Os 50 ms das esperas parciais são
limites, não atrasos adicionados; leituras vazias excepcionais têm pausa de 1 ms.
CancelIoEx conclui o cancelamento antes de reutilizar memória/evento/pilha.
Erros de enquadramento e desconexão preservam o código/contexto Windows.

~~~powershell
.\supervisory\build\test_serial_comm.exe
.\supervisory\build\test_serial_comm.exe --porta COM11
~~~

Os 71 testes determinísticos cobrem configuração, fragmentação, terminadores,
comprimento, caracteres, prazo cumulativo e erros. O custo simulado de escrita
foi adaptado ao novo comprimento de TESTAR, preservando o limite do teste.
O modo físico verifica TESTAR, VERSAO e CRC16. Feche a GUI e monitores seriais.
Consulte [o protocolo atual](serial-protocol.md) para as respostas exatas.
