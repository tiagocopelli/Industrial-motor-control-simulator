# Tradução para português

A migração inclui a interface, documentação, comentários, identificadores próprios,
protocolo serial, cabeçalhos CSV e símbolos exportados pela biblioteca do motor.
Palavras-chave das linguagens e nomes das APIs de terceiros mantêm sua grafia original.
Os nomes dos arquivos e executáveis foram preservados para facilitar sua localização.

## Compatibilidade

- Firmware: 0.5.0.
- Biblioteca Fortran: 0.2.0.
- Executável gráfico: supervisory/build/motor_supervisor.exe.
- Os comandos antigos em inglês não são aliases do novo protocolo.
- Atualize firmware, DLL e supervisório em conjunto.
- Consulte serial-protocol.md para os comandos traduzidos e
  pascal-fortran-integration.md para os símbolos da DLL.
- Os resultados históricos mantêm seus formatos originais. Os arquivos regenerados
  pelos testes foram separados dos originais quando havia cópia verificável por hash.

## Verificação realizada em 9 de dezembro de 2026

- Firmware compilado e gravado; esptool confirmou a integridade por hash.
- 5378 verificações Fortran aprovadas.
- 14 testes Python da API aprovados.
- 2338 verificações Pascal/Fortran aprovadas.
- 71 verificações seriais determinísticas aprovadas.
- 355 verificações determinísticas HIL aprovadas.
- 182 verificações determinísticas da interface e trabalhador aprovadas.
- 13 verificações dos gráficos nativos aprovadas.
- Testes unitários C do PID aprovados.
- 336 vetores internos CRC16 em C aprovados.
- 636 comparações CRC16 C/Python aprovadas, incluindo endereços não alinhados.

Os logs estão em supervisory/build/traducao-pt-br/.

## Validação física após reconexão

Inicialmente, o Windows retornou erro 31 e posteriormente não enumerou nenhuma porta.
Após nova confirmação do usuário, a COM11 voltou a aparecer e os seguintes testes
foram efetivamente executados no ESP32 com firmware 0.5.0:

- 109 verificações seriais do protocolo aprovadas.
- 688 verificações seriais do PID aprovadas; a contagem inclui renovações de medição
  e depende do tempo das transações.
- 523 verificações seriais do CRC aprovadas, incluindo desempenho e segurança.
- 3 verificações físicas do transporte Pascal aprovadas.
- Teste físico de expiração da medição aprovado.
- 119 verificações do ensaio gráfico integrado aprovadas, com DLL Fortran real.

Foram corrigidos os índices de leitura de TELEMETRIA e SAIDA no teste Python do PID,
os nomes dos campos no validador de desempenho CRC e o comprimento dos vetores
aleatórios para respeitar o limite de 64 caracteres com CRC16_XTENSA.
Não foram alterados firmware, ganhos PID ou configurações globais do driver
durante essa validação.

O ensaio gráfico durou 15,009 s, com 738 amostras, período médio de 20,337 ms,
máximo de 24,594 ms e 6 prazos perdidos. A acomodação ocorreu em 1,745 s e o
erro de regime foi 0,500 RPM. A parada remota e a saída zero foram confirmadas.
Esses valores descrevem um ensaio, não uma garantia de tempo real do Windows.
O CSV novo é supervisory/build/traducao-pt-br/ensaio-interface.csv; os resultados
e imagens dos gráficos ficam ao lado. Os CSVs históricos foram preservados.

Para repetir, feche qualquer monitor serial e execute:

~~~powershell
python -m serial.tools.list_ports -v
python tests/test_serial.py COM11 --depurar
python tests/test_pid_serial.py COM11 --depurar
python tests/test_crc16_serial.py COM11 --depurar
~~~

Use a porta efetivamente enumerada caso o Windows atribua outro número.
