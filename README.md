# Simulador Industrial de Controle de Motores

Projeto incremental com quatro linguagens: **C**, **Assembly Xtensa**, **Fortran**
e **Object Pascal/Lazarus**. O controlador PID executa no ESP32; o computador
simula o motor e apresenta o supervisório gráfico.

Versões atuais: **firmware 0.5.0**, protocolo ASCII em português e **DLL 0.2.0**.
A tradução abrange interface, comentários, identificadores próprios, mensagens,
documentação, comandos, respostas, símbolos exportados e novos arquivos CSV.
Palavras-chave das linguagens, APIs das bibliotecas, nomes técnicos de arquivos
e dados históricos permanecem intactos quando necessários.

## Abrir o supervisório

```powershell
.\supervisory\build\motor_supervisor.exe
```

Mantenha `motor_simulator.dll` na mesma pasta. Feche monitores seriais, selecione
COM11 e clique em **Conectar**. Após os diagnósticos e a confirmação de parada,
escolha um novo CSV e clique em **Iniciar**. Não existe reinício automático.

Padrões: referência 1500 RPM, duração 15 s, período 20 ms, carga zero,
Kp=0.08, Ki=0.12 e Kd=0.005. Use ponto decimal nos parâmetros. Durante a
execução, **Aplicar referência** e **Aplicar carga** enviam alterações por fila.
**Parar** cancela a sessão; **Reiniciar** limpa o estado enquanto ocioso.
O fechamento da janela aguarda o encerramento seguro do trabalhador.

## Ambiente e arquitetura

- ESP32 original ESP32-D0WD-V3 / ESP32-WROOM-32D, Xtensa LX6, Flash 4 MB.
- ESP-IDF 6.0.2, FreeRTOS e UART0: GPIO1 TX, GPIO3 RX, 115200 baud, 8N1.
- PID discreto em C, período nominal 20 ms, saída virtual de 0 a 100%.
- CRC-16/MODBUS independente em C e Assembly Xtensa com ABI de janelas.
- Motor DC hipotético de 24 V, precisão dupla e RK4 com subpassos de até 1 ms.
- Fortran 16.2.0 / MSYS2 UCRT64, DLL com oito funções BIND(C).
- Free Pascal 3.2.2 x86_64/Win64 e Lazarus 4.8, LCL e TAChart nativos.
- Um trabalhador Pascal possui a serial, o controlador HIL e a instância Fortran.
  A interface recebe instantâneos a 10 Hz; não executa a malha na tarefa principal.

Pastas: `firmware/`, `simulation/`, `supervisory/`, `tests/` e `docs/`.
Os caminhos conhecidos foram mantidos para facilitar a abertura no VS Code,
no Lazarus e nas ferramentas já instaladas.

## Compilar

Na raiz do projeto:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File simulation/build.ps1 -ExecutarTestes
powershell -NoProfile -ExecutionPolicy Bypass -File supervisory/build.ps1 -ExecutarTestes
```

Os compiladores padrão são `C:\msys64\ucrt64\bin\gfortran.exe`,
`G:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe` e `G:\lazarus\lazbuild.exe`.
Há opções `-Compilador`, `-CompiladorLazarus`, `-DllMotor`,
`-DiretorioBibliotecas`, `-Objdump` e `-SemInterface`.
O perfil Lazarus e os artefatos ficam dentro do projeto. Não há instalação
automática, alteração do PATH global ou cópia indiscriminada de dependências.

Para editar a interface, abra `supervisory/motor_supervisor.lpi` no Lazarus.
Os programas de console e os testes anteriores continuam sendo compilados.

Em um terminal ESP-IDF 6.0.2 ativado:

```powershell
cd firmware
idf.py set-target esp32
idf.py build
idf.py -p COM11 -b 115200 flash
```

O alvo é `esp32`, não ESP32-C3 ou ESP32-S3. A Flash permanece configurada
para 4 MB. Feche a GUI antes de gravar ou executar outro cliente serial.

## Protocolo em português

Linhas ASCII terminadas por LF; CRLF também é aceito. Os comandos diferenciam
maiúsculas e minúsculas. Exemplo:

```text
TESTAR
PRONTO
VERSAO
VERSAO:0.5.0
DEFINIR_RPM:1500
OK:1500
MEDICAO:1000
OK:MEDICAO:1000
INICIAR
OK:INICIAR
ESTADO
ESTADO:EM_EXECUCAO,1500
PARAR
OK:PARAR
```

Também existem `AJUDA`, `DEFINIR_PID`, `LER_PID`, `LER_SAIDA`,
`REINICIAR_PID`, `TELEMETRIA`, `CRC16`, `CRC16_C`, `CRC16_XTENSA`,
`CRC16_TESTAR` e `CRC16_DESEMPENHO`. Não há eco, mensagem periódica ou console
concorrente na UART. O limite continua sendo 64 bytes por comando.

**Migração incompatível:** clientes antigos do firmware 0.4.0 e bibliotecas
que procuram os símbolos ingleses da DLL 0.1.0 precisam ser atualizados.
Atualize firmware, DLL, supervisório e scripts em conjunto. A GUI rejeita
versões incompatíveis em vez de tentar operar com um protocolo diferente.
Consulte [o protocolo completo](docs/serial-protocol.md) e
[a API Fortran](docs/motor-simulation.md).

## Segurança e limitações

A proteção do ESP32 expira após 500 ms sem medição válida. O computador usa
um limite conservador de 400 ms. Expiração, desconexão, resposta inválida,
falha numérica ou erro de registro bloqueiam a sessão e zeram a saída virtual.
Uma medição recebida depois de uma falha não reinicia o PID: é necessário um
novo comando de início. Quando possível, o encerramento confirma parada,
saída zero e estado parado. Sem confirmação, a GUI informa a incerteza.

Não há PWM físico. A planta pode inverter ou ultrapassar 3000 RPM sob torque
externo; o HIL rejeita essa situação, sem saturar artificialmente o modelo.
Os ganhos são provisórios e não foram ressintonizados na tradução. Windows
não oferece garantia de tempo real rígido.

## Testes e resultados

```powershell
python tests/test_motor_api.py
.\supervisory\build\test_serial_comm.exe --porta COM11
python tests/test_serial.py COM11 --depurar
python tests/test_pid_serial.py COM11 --depurar
python tests/test_crc16_serial.py COM11 --depurar
.\supervisory\build\test_hil_controller.exe --expiracao-fisica COM11
```

Os testes Python de comunicação exigem pyserial no ambiente selecionado.
Execute os clientes físicos sequencialmente. A suíte serial básica pressupõe
o estado inicial parado e referência zero; use-a antes dos ensaios HIL.
Há testes de C, modelo Fortran, ABI, transporte, PID, CRC, concorrência,
cancelamento, falhas, fila, instantâneos e limites dos gráficos.

Os resultados históricos anteriores à tradução foram preservados. Na etapa
7.3.1, a correção da leitura UART reduziu a média de aproximadamente 100 ms
para 2,262–4,741 ms no Pascal. Os ensaios de referência fixa tiveram período
médio de 20,326 ms e zero atrasos acima de 1 ms em 738 ciclos por ensaio.
Na GUI da etapa 7.4, os ensaios base/referência/carga mediram 20,337 / 20,298 /
20,273 ms, com 1/738, 2/739 e 1/740 prazos perdidos. Esses números pertencem
às versões anteriores, não constituem novas medições da versão 0.5.0.

Os arquivos novos usam cabeçalhos em português e ponto decimal. Os CSVs/JSONs
históricos mantêm a grafia original para não adulterar os registros. O analisador
de latência aceita os cabeçalhos antigos e novos e gera uma cópia derivada em
português. As cópias de segurança da tradução ficam em
`supervisory/build/traducao-pt-br/originais/`.

## Artigo

[Leia o artigo do projeto em PDF](Artigo_Simulador_Industrial_de_Motores.pdf)

## Documentação

- [Exportação Excel com tabela formatada e gráficos](docs/exportacao-planilha.md).
- [Operação e arquitetura da GUI](docs/supervisory-gui.md).
- [Integração HIL e definições das métricas](docs/hil-integration.md).
- [Diagnóstico e otimização da latência](docs/serial-latency-optimization.md).
- [Controlador PID](docs/pid-controller.md).
- [CRC16, ABI Xtensa e desempenho](docs/crc16-assembly.md).
- [Modelo matemático e API Fortran](docs/motor-simulation.md).
- [Integração Pascal–Fortran](docs/pascal-fortran-integration.md).
- [Transporte serial Pascal](docs/pascal-serial-communication.md).
- [Compilação do simulador](simulation/README.md) e [supervisório](supervisory/README.md).
