# Supervisório Pascal e Lazarus

O supervisório conecta o PID do ESP32 à planta Fortran pela USB-UART.
A versão traduzida exige firmware **0.5.0** e DLL **0.2.0**. Os ganhos padrão
permanecem 0.08 / 0.12 / 0.005; não houve nova sintonia.

## Compilar e abrir

~~~powershell
powershell -NoProfile -ExecutionPolicy Bypass -File supervisory/build.ps1 -ExecutarTestes
.\supervisory\build\motor_supervisor.exe
~~~

Abra motor_supervisor.lpi no Lazarus para editar a interface. O perfil Lazarus,
as unidades e os executáveis gerados ficam dentro de build/. Não há instalação
automática nem alteração do PATH global ou do perfil global da IDE.

Parâmetros: -Compilador, -CompiladorLazarus, -DllMotor, -DiretorioBibliotecas,
-Objdump, -ExecutarTestes e -SemInterface. Os padrões usam FPC 3.2.2/Lazarus 4.8
em G:\lazarus, a DLL em simulation/build/ e bibliotecas em C:\msys64\ucrt64\bin.
Somente dependências efetivamente importadas são copiadas e registradas no
manifesto. A DLL atual não exigiu bibliotecas GNU adicionais.

## Operação

1. Feche monitores seriais, selecione COM11 e clique em **Conectar**.
2. Aguarde os diagnósticos e a confirmação de parada remota.
3. Configure referência, duração, período, carga e ganhos, usando ponto decimal.
4. Escolha um novo CSV e clique em **Iniciar**.
5. Durante a sessão, **Aplicar referência** e **Aplicar carga** enfileiram alterações.
6. **Parar** cancela; aguarde a confirmação de saída zero e estado parado.
7. **Reiniciar** limpa o estado ocioso. Após falha, reconheça o bloqueio,
   reconecte explicitamente e solicite uma nova sessão.

Padrões: 1500 RPM, 15 s, 20 ms, carga zero. A GUI recebe instantâneos a 10 Hz,
enquanto o trabalhador mantém o período HIL nominal de 20 ms. Cada uma das
cinco séries mantém até 1500 pontos. Nenhuma telemetria fictícia é gerada.

## Módulos e propriedade

- serial_comm.pas: TPortaSerial e E/S Windows nativa, LF/CRLF e prazos.
- protocol.pas: TSessaoProtocolo e validação das respostas.
- motor_api.pas: TBibliotecaMotor e ABI C da DLL.
- hil_controller.pas: TControladorHIL, integração temporal e segurança.
- hil_worker.pas: TTrabalhadorHIL, fila e instantâneos.
- data_logger.pas: TRegistradorDados e TMetricasExecucao.
- main_form.pas/.lfm: TFormularioPrincipal, LCL e TAChart.

O trabalhador é o único proprietário da serial e da instância Fortran.
A fila aceita 32 comandos; cancelamento não depende de espaço nessa fila.
Uma memória intermediária guarda 512 amostras; as séries e os registros de
eventos também são limitados. A GUI não usa sincronização bloqueante por ciclo.
O fechamento aguarda a liberação segura, sem bloquear a interface durante a sessão.
O limite do computador é 400 ms; o firmware expira a medição em 500 ms.
Falhas bloqueiam, zeram a saída virtual e não provocam recuperação automática.
Parada remota não confirmada é informada explicitamente.

## Console e testes

~~~powershell
.\supervisory\build\motor_demo.exe --ciclo-ativo 50 --carga 0 --saida motor_pascal_novo.csv
.\supervisory\build\hil_demo.exe --porta COM11 --referencia 1500 --duracao 15 --periodo-ms 20 --saida hil_novo.csv
.\supervisory\build\serial_benchmark.exe --porta COM11 --quantidade 100 --saida serial_novo.csv
~~~

Caminhos relativos de DLL/CSV resolvem ao lado do executável. A demonstração
local gera 501 linhas em 10 segundos simulados. Escolha nomes novos, pois os
programas de console podem substituir a saída. Os testes incluem
test_motor_pascal, test_serial_comm, test_hil_controller, test_hil_worker e
test_supervisory_gui; o último aciona o próprio formulário LCL em ensaios físicos
explicitamente solicitados. Os testes determinísticos não abrem a porta real.

Os CSVs históricos em build/gui-74/ e build/latency-731/ permanecem no formato
original; os novos cabeçalhos estão em português. Consulte o
[guia da GUI](../docs/supervisory-gui.md), o [HIL](../docs/hil-integration.md)
e o [protocolo](../docs/serial-protocol.md).
