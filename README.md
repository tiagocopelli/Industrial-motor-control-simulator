# Simulador industrial de controle de motores

[![Testes em C](https://github.com/tiagocopelli/Industrial-motor-control-simulator/actions/workflows/testes-c.yml/badge.svg?branch=main)](https://github.com/tiagocopelli/Industrial-motor-control-simulator/actions/workflows/testes-c.yml)

**Como o controlador reage quando a carga do motor aumenta?** Neste projeto, um ESP32 real executa o controle PID de velocidade de um motor CC virtual de 24 V. Pelo supervisório no Windows, é possível alterar a referência e o torque de carga durante o ensaio, acompanhar a resposta e exportar os resultados para Excel.

O projeto usa *hardware-in-the-loop* (HIL). O controlador roda na placa, e o computador calcula a resposta do motor. Assim, é possível estudar atrasos de comunicação, saturação e perda de medições com apenas um ESP32 e um cabo USB de dados, sem acionar um motor físico.

[Artigo em PDF](Artigo_Simulador_Industrial_de_Motores.pdf) · [Interface gráfica](docs/supervisory-gui.md) · [Integração HIL](docs/hil-integration.md) · [Relatório Excel](docs/exportacao-planilha.md)

![Supervisório em português com gráficos de velocidade, saída do PID, corrente e torque](docs/imagens/supervisorio.jpg)

*Figura 2 do artigo, página 4. A referência é de 1.500 RPM. O painel registra 1.499,50 RPM ao fim do ensaio e confirma a parada remota. [Abrir a captura](docs/imagens/supervisorio.jpg).*

## Como a malha funciona

```mermaid
flowchart TD
    A["Supervisório em Object Pascal"] -->|"Referência, ganhos e velocidade medida"| B["ESP32 • PID em C"]
    B -->|"Saída de 0 a 100%"| A
    A -->|"Saída e torque de carga"| C["Motor CC • Fortran e RK4"]
    C -->|"Velocidade, corrente e torque"| A
    A --> D["Gráficos e registro CSV"]
    D --> E["Relatório XLSX"]
```

| Parte | Implementação | Função |
| --- | --- | --- |
| [Controlador](firmware/main/pid.c) | C e FreeRTOS | Executa o PID a cada 20 ms nominais, limita a saída e monitora o tempo sem medições válidas. |
| [Diagnóstico](docs/crc16-assembly.md) | C e Assembly Xtensa | Compara implementações de CRC-16/MODBUS. O autoteste usa 336 vetores. O CRC de diagnóstico não protege cada mensagem serial. |
| [Motor virtual](docs/motor-simulation.md) | Fortran, DLL 0.2.0 | Integra as equações elétricas e mecânicas em precisão dupla por Runge–Kutta de quarta ordem, com subpassos de até 1 ms. |
| [Supervisório](supervisory/README.md) | Object Pascal, Lazarus, LCL e TAChart | Coordena a comunicação serial e a DLL em uma tarefa separada. A interface recebe atualizações a 10 Hz. |

## Escolha como executar

| Objetivo | Requisitos | Primeiro passo |
| --- | --- | --- |
| Testar o PID e o CRC em C | GCC, sem placa | [Testes locais](#testes-locais) |
| Simular o motor em malha aberta | Windows 64 bits e GNU Fortran | [Motor sem ESP32](#motor-sem-esp32) |
| Fechar a malha com o controlador real | Windows, Fortran, Lazarus, ESP-IDF e ESP32 original | [Ensaio com ESP32](#ensaio-com-esp32) |

Execute os comandos na raiz do repositório. Os exemplos de porta usam `COM11`. Substitua esse valor pela porta atribuída ao seu dispositivo.

### Testes locais

O [GitHub Actions](https://github.com/tiagocopelli/Industrial-motor-control-simulator/actions/workflows/testes-c.yml) executa as suítes de PID e CRC16 em tarefas separadas a cada atualização da branch `main` e em pull requests. Para repetir a verificação pelo GitHub, abra o fluxo **Testes em C** e selecione **Run workflow**.

Em um terminal Linux com GCC, compile e execute as duas suítes independentes do hardware.

```bash
gcc -std=c11 -Wall -Wextra -Werror -Ifirmware/main tests/test_pid.c firmware/main/pid.c -lm -o /tmp/test_pid
/tmp/test_pid
gcc -std=c11 -Wall -Wextra -Werror -Ifirmware/main tests/test_crc16.c firmware/main/crc16.c -o /tmp/test_crc16
/tmp/test_crc16
```

Resultados reproduzidos em 18/12/2026 com o código da [revisão 7993884](https://github.com/tiagocopelli/Industrial-motor-control-simulator/commit/7993884751865e9175dae967c77e421239129817).

| Suíte | Resultado | Abrangência |
| --- | --- | --- |
| [PID](tests/test_pid.c) | Aprovada | Ações P, I e D, saturação, reinício, expiração e parâmetros inválidos |
| [CRC16](tests/test_crc16.c) | 336 vetores, zero falhas | Uma implementação em C, resumo `A50F7A4D` |

Esses testes não executam Assembly Xtensa, a DLL, a interface gráfica ou a comunicação com o ESP32.

### Motor sem ESP32

No PowerShell, compile o modelo com GNU Fortran 16.2.0 do MSYS2 UCRT64. O exemplo gera dez segundos de tempo simulado com ciclo ativo de 50% e carga zero. Use um arquivo novo para preservar ensaios anteriores.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File simulation/build.ps1 -ExecutarTestes
$env:PATH = 'C:\msys64\ucrt64\bin;' + $env:PATH
$arquivo = "simulation/build/motor_$(Get-Date -Format yyyyMMdd_HHmmss_fff).csv"
.\simulation\build\motor_simulator.exe --ciclo-ativo 50 --carga 0 --duracao 10 --saida $arquivo
```

O programa de console avança o tempo simulado sem esperar o tempo real. Consulte o [guia da simulação](simulation/README.md) para os parâmetros e o formato das colunas.

### Ensaio com ESP32

Use o ESP32 original Xtensa LX6 com 4 MB de flash, como o ESP32-WROOM-32D. A configuração atual não se destina ao ESP32-C3 ou ESP32-S3. A comunicação usa UART0, GPIO1 para TX e GPIO3 para RX, a 115200 baud, 8N1.

<img src="docs/imagens/esp32.jpg" width="420" alt="ESP32 conectado ao computador por USB">

*Figura 1 do artigo, página 2. A placa executa o PID. O computador simula a resposta do motor.*

**1. Compile o supervisório.** A DLL gerada no passo anterior deve estar em `simulation/build/`. O ambiente de referência usa Free Pascal 3.2.2 e Lazarus 4.8 para Win64.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File supervisory/build.ps1 -ExecutarTestes
```

Os scripts procuram o gfortran em `C:\msys64\ucrt64\bin` e o Lazarus em `G:\lazarus`. Para outras instalações, consulte os parâmetros de [compilação do motor](simulation/build.ps1) e do [supervisório](supervisory/build.ps1). Para editar a interface, abra [motor_supervisor.lpi](supervisory/motor_supervisor.lpi).

**2. Grave o firmware 0.5.0.** Em um terminal ESP-IDF 6.0.2 ativado, feche os clientes seriais e confirme a porta da placa antes de gravar.

```powershell
cd firmware
idf.py set-target esp32
idf.py build
idf.py -p COM11 -b 115200 flash
cd ..
```

**3. Abra o supervisório.** Mantenha `motor_simulator.dll` na mesma pasta do executável.

```powershell
.\supervisory\build\motor_supervisor.exe
```

1. Selecione a porta e clique em **Conectar**. Aguarde a confirmação dos diagnósticos e do estado parado.
2. Para o primeiro ensaio, use 1500 RPM, 15 s, período de 20 ms e carga zero. Os ganhos provisórios são Kp = 0.08, Ki = 0.12 e Kd = 0.005. Digite os decimais com ponto.
3. Escolha um CSV novo e clique em **Iniciar**. Observe a distância entre a referência e a velocidade simulada.
4. Em outro ensaio, mantenha a referência e use **Aplicar carga** durante a execução. Compare a variação da velocidade, da corrente e da saída do PID. Para estudar uma mudança de velocidade separadamente, use **Aplicar referência** em um terceiro ensaio.
5. Ao concluir ou após **Parar**, aguarde a confirmação de parada. Clique em **Exportar tabela** e escolha **Planilha Excel com gráficos**. O CSV original é preservado.

A aba **Resumo** reúne a raiz do erro quadrático médio (RMSE) da velocidade, os períodos de execução, os prazos perdidos e quatro gráficos. A aba **Dados** contém as 17 colunas do registro para análise.

## Protocolo

As linhas ASCII terminam em LF. O protocolo também aceita CRLF. Os comandos diferenciam
maiúsculas e minúsculas. Esta sequência alterna comandos e respostas.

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

## Segurança e limitações

A proteção do ESP32 expira após 500 ms sem medição válida. O computador usa
um limite conservador de 400 ms. Expiração, desconexão, resposta inválida,
falha numérica ou erro de registro bloqueiam a sessão e zeram a saída virtual.
Uma medição recebida depois de uma falha não reinicia o PID: é necessário um
novo comando de início. Quando possível, o encerramento confirma parada,
saída zero e estado parado. Sem confirmação, a GUI informa a incerteza.

Não há PWM físico. A planta pode inverter ou ultrapassar 3000 RPM sob torque
externo. O HIL rejeita essa situação, sem saturar artificialmente o modelo.
Os ganhos são provisórios e não foram ressintonizados na tradução.

## Testes de integração

Use Python de 64 bits com pySerial para os testes seriais. Comece com o ESP32 recém-reiniciado, parado e com referência zero. Feche a interface e o monitor serial. Execute um cliente por vez.

```powershell
python tests/test_motor_api.py
python tests/test_serial.py COM11 --depurar
.\supervisory\build\test_serial_comm.exe --porta COM11
python tests/test_pid_serial.py COM11 --depurar
python tests/test_crc16_serial.py COM11 --depurar
.\supervisory\build\test_hil_controller.exe --expiracao-fisica COM11
```

## Ensaio de referência fixa descrito no artigo

O [artigo](Artigo_Simulador_Industrial_de_Motores.pdf) descreve um ensaio da versão em português com referência de 1.500 RPM. Foram coletadas 738 amostras em 15,009 s. O período médio foi de 20,337 ms, o tempo de acomodação foi de 1,745 s e o erro de regime foi de 0,500 RPM.

O texto relata seis perdas de prazo, enquanto o painel da figura 2 indica duas. A captura ilustra a interface. Sem o CSV original, não é possível confirmar se os dois registros correspondem à mesma execução.

## Medições históricas

Os valores abaixo foram registrados antes da versão 0.5.0. Para comparar versões, repita os ensaios nas mesmas condições.

| Ensaio | Resultado registrado |
| --- | --- |
| [Leitura UART no Pascal](docs/serial-latency-optimization.md) | Média de aproximadamente 100 ms antes da correção e de 2,262 a 4,741 ms depois |
| [Referência fixa](docs/hil-integration.md) | Período médio de 20,326 ms e nenhum atraso acima de 1 ms em 738 ciclos por ensaio |
| [Interface gráfica](docs/supervisory-gui.md) | Prazos perdidos em 1 de 738 ciclos no ensaio base, 2 de 739 na troca de referência e 1 de 740 na mudança de carga |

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
