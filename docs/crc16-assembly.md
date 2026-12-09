# CRC16 em C e Assembly Xtensa

CRC-16/MODBUS: início FFFF, polinômio refletido A001, XOR final zero.
O vetor ASCII 123456789 produz 4B37. As implementações são independentes:

~~~c
uint16_t crc16_modbus_c(const uint8_t *dados, size_t comprimento);
uint16_t crc16_modbus_xtensa(const uint8_t *dados, size_t comprimento);
~~~

Comprimento zero retorna FFFF e admite NULL. Para comprimento não nulo, o
chamador fornece memória válida. Não se exige alinhamento nem se lê além do
intervalo. Cada byte é incorporado por XOR e seguido por oito deslocamentos.

## ABI

ESP32 original, Xtensa LX6 e ABI com janelas, verificada no compilador instalado.
A compilação falha se a macro da ABI não estiver definida. Após entry, a2 recebe
dados e a3 o comprimento; a2 devolve 16 bits sem sinal. a4 guarda CRC, a5 o
polinômio, a6 o byte/bit menos significativo e a7 o contador. a0/a1 seguem
entry/retw. O quadro tem 32 bytes alinhados a 16. A rotina não chama C nem
usa registradores superiores preservados, especiais ou de laço de hardware.
Diretivas GNU e opcodes permanecem na sintaxe obrigatória do montador.

## Testes e desempenho

O conjunto compartilhado testa padrão, vazio, byte único, 00/FF, todos os 256
bytes, comprimentos variados, posições desalinhadas e dados de semente fixa.
A referência Python é independente. O autoteste embarcado usa 336 vetores e
duas implementações, com resumo ABA20F99. O modo de fluxo permite validar o C
mesmo quando o compilador do computador e Python têm ponteiros de larguras diferentes.

~~~powershell
gcc -std=c11 -Wall -Wextra -Werror -Ifirmware/main tests/test_crc16.c firmware/main/crc16.c -o tests/test_crc16.exe
.\tests\test_crc16.exe
python tests/test_crc16_serial.py COM11 --depurar
xtensa-esp-elf-objdump -d firmware/build/industrial_motor_control_simulator.elf > firmware/build/desmontagem.txt
~~~

Procure crc16_modbus_xtensa, entry, retw e chamadas reais no ELF.
O nome anterior crc16_modbus_asm foi substituído, preservando algoritmo e ABI.

esp_cpu_get_cycle_count mede as duas funções no mesmo núcleo, com aquecimento,
vetores idênticos de 16/64/256/1024 bytes e 1000 iterações por função/tamanho.
A chamada indireta e o contador têm custo equivalente. A ordem é alternada;
resultados vão a uma variável volatile. Lotes cedem processamento sem mascarar
interrupções. Só se inicia parado, bloqueando INICIAR durante o trabalho.

São emitidos média, mediana, ciclos por byte e razões C/Xtensa. Interrupções
e escalonamento integram a medição. Não se presume que Assembly seja mais rápido
nem se extrapolam resultados de uma compilação para outra. Os comandos em
português e os campos de resposta estão em [serial-protocol.md](serial-protocol.md).
