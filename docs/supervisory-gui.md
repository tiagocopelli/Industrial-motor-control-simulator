# Interface supervisória Lazarus

Aplicação nativa Win64 com LCL e TAChart. A versão traduzida usa firmware
**0.5.0**, DLL **0.2.0**, comandos e novos CSVs em português. Não houve mudança
das equações, ganhos ou proteções. A planta é hipotética e virtual; não há PWM
nem motor físico acionado. Palavras-chave, APIs e nomes técnicos de arquivos
mantêm a sintaxe exigida pelas ferramentas. Diálogos do Windows podem seguir
o idioma do sistema.

## Compilar e abrir

~~~powershell
powershell -NoProfile -ExecutionPolicy Bypass -File supervisory/build.ps1 -ExecutarTestes
.\supervisory\build\motor_supervisor.exe
~~~

Para editar, abra supervisory/motor_supervisor.lpi. O formulário usa o recurso
main_form.lfm e cria os grupos/controles em main_form.pas. Há alinhamento,
ancoragem, redimensionamento dos gráficos e rolagem lateral. Tamanho mínimo:
1100 x 760; uma janela mais alta melhora a leitura.

-CompiladorLazarus permite outro lazbuild; -SemInterface mantém apenas console.
O padrão é Lazarus 4.8/FPC 3.2.2 em G:\lazarus e Fortran UCRT64 já compilado.
O perfil fica em supervisory/build/lazarus-profile. A compilação usa unidades
Win64/win32 LCL/TAChart pré-compiladas, sem reinstalar pacotes, alterar o PATH
global ou o perfil global da IDE. Só copia dependências reais da DLL; a versão
otimizada atual não exigiu bibliotecas GNU adicionais.

## Operação

1. Feche monitores seriais. Atualize a lista ou informe COM11 manualmente.
   A listagem QueryDosDeviceW não abre portas. Baud fixo: 115200, 8N1.
2. Conectar carrega/inicializa a DLL, abre a serial, aguarda a inicialização,
   descarta dados iniciais uma vez e verifica TESTAR, versão, CRC 4B37, parada,
   saída zero e estado. PRONTO significa conectado com parada confirmada.
3. Configure o próximo ensaio: referência 1500 RPM, duração 15 s, período 20 ms,
   carga zero, Kp=0.08, Ki=0.12 e Kd=0.005. Use ponto decimal. Referência:
   inteiro 0–3000; duração até 600 s; período 20–200 ms; ganhos não negativos
   finitos e compatíveis com float; carga finita e com sinal.
4. Escolha um CSV novo e clique em Iniciar. Arquivos existentes, pastas ausentes
   e caminhos vazios são rejeitados. Caminhos relativos resolvem ao lado do
   executável. Cada nova sessão precisa de nome novo.
5. Em execução, editar referência/carga não basta: clique em Aplicar referência
   ou Aplicar carga. A alteração passa pela fila. Ganhos, período e duração
   ficam bloqueados durante a execução. Não existe sintonia automática.
6. Parar solicita cancelamento. PARANDO não é confirmação de parada remota.
   PRONTO só é restaurado após as verificações de saída e estado. Ao terminar
   a duração, uma conexão saudável permanece aberta para outro início explícito.
7. Reiniciar, enquanto ocioso, limpa o modelo, histórico PID, dados e gráficos;
   numa conexão saudável também zera referência/medição remotas. Os campos de
   entrada desejados são mantidos. Após falha, reconhece o bloqueio e permanece
   desconectado; reconecte e inicie explicitamente.
8. Desconectar cancela, tenta confirmar parada e libera serial/DLL. Não há
   recuperação automática. Fechar a janela mantém o processamento de mensagens
   até o trabalhador terminar.
9. O CSV é registrado pelo módulo existente. A indicação do caminho não
   comprova uma escrita que falhou. Exportar cópia salva o CSV fechado em novo
   destino; Salvar registro exporta os eventos retidos. Limpar gráficos não
   altera o controlador, o CSV ou as métricas.

Carga positiva no repouso pode inverter o modelo, ocasionando parada segura
por faixa inválida. Para perturbação, aplique a carga depois da aceleração.
Uma telemetria antiga pode permanecer visível ao encerrar; o estado/saída
virtual de encerramento é informado separadamente.

## Concorrência e propriedade

TTrabalhadorHIL cria, possui e libera transporte, sessão DLL e relógio em sua
tarefa. A GUI só envia solicitações e recebe cópias. Um mutex nomeado impede
duas instâncias da aplicação; a porta também é aberta exclusivamente. A DLL
Fortran é uma única instância e não é chamada pela tarefa principal.

A fila aceita 32 registros FIFO, rejeitando excesso sem alterar o estado.
Aplica no máximo uma operação externa por ciclo. Parar/Desconectar/Sair usam
solicitações atômicas fora da fila. Filas são limpas nas fronteiras de sessão.
O trabalhador ocioso bloqueia em evento, com verificação de comunicação a
cada 500 ms. O HIL usa o temporizador. Não há espera ocupada nem Synchronize
bloqueante por amostra.

O coordenador ganhou retenção opcional de recursos, cancelamento e atualização
externa; o padrão do console permanece liberar. Referência renova medição antes
da configuração e no ciclo normal. Carga preserva a integração sob o valor
anterior até a troca. Não se aplica saída retroativamente.

Instantâneos e amostras são extraídos atomicamente a 10 Hz sob travas curtas.
A memória intermediária guarda 512 amostras, descartando as mais antigas se a
GUI atrasar; o contador mostra esses descartes. CSV e métricas preservam todas
as amostras do coordenador. Cinco séries TAChart mantêm até 1500 pontos cada,
aproximadamente 30 s a 50 Hz. O trabalhador retém 256 eventos e a GUI 500 linhas;
eventos descartados não são recuperáveis se não foram exportados.

## Telemetria e métricas

Cartões: referência, velocidade, erro, ciclo ativo virtual, corrente, torque
do motor/carga, período real, variação, tempo decorrido, estado e janela de
medição. Antes de medir: N/D. Saída/estado vêm do ESP32, enquanto velocidade,
corrente e torque vêm da DLL Fortran real. Não há dados aleatórios na produção.

As nove métricas usam TMetricasExecucao: subida, acomodação, sobressinal,
erro em regime, RMSE, período médio/máximo, RMS da variação e prazos perdidos.
Novas sessões limpam o histórico anterior. Resultados durante a execução são
provisórios. Mudança de referência torna as quatro métricas de referência
única N/D, sem significar automaticamente falha de acompanhamento.
As definições completas estão em [hil-integration.md](hil-integration.md).

## Proteções

Proteção embarcada de 500 ms e limite do computador de 400 ms preservados.
Respostas inválidas, expiração, desconexão, falhas de modelo/DLL/registro
bloqueiam a sessão e zeram a saída virtual. Só se afirma parada remota após
PARAR confirmado, saída zero e estado parado. Uma confirmação anterior é
última observação, não garantia contínua após desconexão.

Fechar a janela aguarda CSV fechado, serial liberada, DLL descarregada e
trabalhador concluído. Sem confirmação de parada numa conexão utilizada,
é exibido um aviso explícito antes do fechamento. Terminação forçada ou
falha do Windows pode impedir a limpeza; não há garantia de tempo real rígido.

## Validação e registros históricos

Antes da tradução passaram 2338 testes Pascal/Fortran, 71 de transporte,
355 HIL, 182 de trabalhador/estados e 13 de gráficos. Modelo Fortran:
5378 verificações; API Python: 14 testes. Houve três testes nativos físicos,
109/688/523 respostas seriais/PID/CRC e verificação da proteção de medição.
Os testes novos cobrem fila, limites, instantâneos, cópias, estados, parâmetros,
cancelamento antes de iniciar, atualização de referência/carga, falhas,
parada não confirmada, bloqueio, encerramento e destruição sem início.

O teste nativo test_supervisory_gui cria o mesmo formulário e ciclo LCL,
aciona os próprios controles, usa COM11/DLL reais e exporta métricas e gráficos.
Não é um ensaio de console renomeado. A automação externa do desktop não
conseguiu localizar a janela na etapa original; não se alegou uma aceitação
visual completa. Os gráficos exportados foram inspecionados.

Os ensaios de 15 s da etapa 7.4, com versões anteriores e ganhos originais:

| Ensaio | Amostras | Média/máximo ms | Prazos perdidos | RMSE RPM | Parada |
| --- | ---: | --- | ---: | ---: | --- |
| 1500 RPM | 738 | 20,337 / 20,972 | 1 | 141,589 | Confirmada |
| 1000 → 1500 RPM | 739 | 20,298 / 21,389 | 2 | 91,506 | Confirmada |
| 1000 RPM, carga 0 → 0,05 | 740 | 20,273 / 20,957 | 1 | 78,598 | Confirmada |

Base: acomodação 1,850798 s, subida 0,692071 s, sobressinal 0,001453%,
erro em regime 0,499796 RPM e RMS da variação 0,547788 ms. Seu atraso único
foi na fronteira final encurtada: ciclo 9,671700 ms e atraso 8,647300 ms,
terminando em 15,008647 s. Não foi ocultado em favor do resultado anterior zero.

A referência apareceu aplicada em 5,170304 s; quatro métricas fixas são N/D.
A carga apareceu em 5,152243 s; acomodação global em 6,228057 s desde o início,
não depois do degrau. Subida 0,487196 s, sobressinal 0,004643%, erro 0,449886 RPM.
O ensaio de carga também perdeu apenas a fronteira final encurtada.
As janelas máximas foram 32,465 / 32,925 / 24,910 ms, menores que 400 ms.

O fechamento durante execução interrompeu uma sessão solicitada de 60 s em
aproximadamente 1,056036 s: 52 amostras, média 20,308387 ms, zero atrasos,
recursos liberados e parada confirmada. Esses arquivos e PNGs continuam em
supervisory/build/gui-74/, com cabeçalhos originais e hashes preservados.
Os resultados da versão traduzida ficam separados em build/traducao-pt-br/.
Não são inventadas novas medições nem atribuídos números antigos à versão nova.

## Reproduzir e aceitar manualmente

~~~powershell
powershell -NoProfile -ExecutionPolicy Bypass -File supervisory/build.ps1 -ExecutarTestes
.\supervisory\build\test_serial_comm.exe --porta COM11
.\supervisory\build\test_hil_controller.exe --expiracao-fisica COM11
.\supervisory\build\test_supervisory_gui.exe --fisico base "$PWD\supervisory\build\ensaio_base.csv"
.\supervisory\build\test_supervisory_gui.exe --fisico referencia "$PWD\supervisory\build\ensaio_referencia.csv"
.\supervisory\build\test_supervisory_gui.exe --fisico carga "$PWD\supervisory\build\ensaio_carga.csv"
.\supervisory\build\test_supervisory_gui.exe --fisico fechar "$PWD\supervisory\build\ensaio_fechar.csv"
~~~

Use nomes novos, pasta existente e clientes físicos sequenciais. O teste físico
só inicia por solicitação explícita de linha de comando. A tradução alterou
os nomes das opções/cenários, dos campos e dos símbolos da DLL.

Verificação manual: abrir, redimensionar e conferir rótulos/legendas; conectar
e conferir diagnósticos; rejeitar NaN e CSV existente; simular 1500 RPM/15 s;
alterar referência e carga durante execução; parar/reiniciar; limpar gráficos
sem limpar métricas; exportar CSV/eventos para novos destinos; fechar durante
execução; desconectar USB para conferir bloqueio e aviso de parada incerta;
reconhecer, reconectar e iniciar novamente, sem recuperação automática.
Esses testes virtuais não certificam segurança de um motor físico.

## Exportação formatada

O botão **Exportar tabela** permite salvar uma **Planilha Excel com gráficos
(.xlsx)** ou uma cópia CSV. O XLSX inclui as abas Resumo e Dados, quatro gráficos,
tabela com filtros, linhas alternadas, unidades e cabeçalho fixo. Use um nome novo.
O CSV original da sessão é preservado. Consulte [Exportação de tabela e gráficos](exportacao-planilha.md).
