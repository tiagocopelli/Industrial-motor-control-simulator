/* CRC-16/MODBUS independente para o ESP32 original, Xtensa LX6.
 * O compilador ESP-IDF instalado usa a ABI WINDOWED, verificada por
 * -Q --help=target e pelas instruções ELF call8/entry/retw. A compilação
 * falha em vez de adotar silenciosamente uma ABI incorreta.
 *
 * Após entry: a2=dados e a3=comprimento; retorna 16 bits sem sinal em a2.
 * a4=CRC, a5=polinômio, a6=byte atual/bit menos significativo, a7=contador de bits.
 * Somente os registradores a2-a7 da janela da rotina são modificados. a0
 * (endereço de retorno) e a1 (ponteiro da pilha) seguem entry/retw. Não são
 * usados registradores superiores preservados, especiais ou de laço de hardware.
 * entry reserva um quadro de 32 bytes, alinhado a 16 bytes, necessário ao
 * salvamento de janelas de registradores. Esta função não realiza chamadas. */
#ifndef __XTENSA_WINDOWED_ABI__
#error "crc16_modbus_xtensa exige a ABI com janelas de registradores Xtensa"
#endif

    .section .text.crc16_modbus_xtensa,"ax",@progbits
    .align 4
    .global crc16_modbus_xtensa
    .type crc16_modbus_xtensa,@function
crc16_modbus_xtensa:
    entry   a1, 32
    movi    a4, -1             /* FFFFFFFF; extrair os 16 bits inferiores para obter FFFF. */
    extui   a4, a4, 0, 16
    movi    a5, 0xa0           /* Construir A001 sem carregar uma constante de um conjunto de literais. */
    slli    a5, a5, 8
    addi    a5, a5, 1
    beqz    a3, .Lcrc_done     /* Comprimento zero retorna FFFF, inclusive quando dados é NULL. */
.Lcrc_byte:
    l8ui    a6, a2, 0          /* Carregar exatamente um byte dentro do comprimento restante. */
    addi    a2, a2, 1          /* Avançar um byte; as leituras de byte aceitam qualquer alinhamento. */
    xor     a4, a4, a6         /* Incorporar o byte na parte menos significativa do CRC. */
    movi    a7, 8
.Lcrc_bit:
    extui   a6, a4, 0, 1       /* Guardar o bit menos significativo antes do deslocamento à direita. */
    srli    a4, a4, 1          /* Deslocamento lógico, sem extensão do sinal. */
    beqz    a6, .Lcrc_no_xor
    xor     a4, a4, a5         /* Polinômio de realimentação refletido A001. */
.Lcrc_no_xor:
    addi    a7, a7, -1
    bnez    a7, .Lcrc_bit      /* Oito etapas de bit para cada byte. */
    addi    a3, a3, -1
    bnez    a3, .Lcrc_byte     /* Não carregar outro byte após o comprimento chegar a zero. */
.Lcrc_done:
    mov     a2, a4             /* O CRC permanece entre 0 e FFFF; o XOR final é zero. */
    retw                      /* Retornar e restaurar a janela de registradores do chamador. */
    .size crc16_modbus_xtensa, .-crc16_modbus_xtensa

    .section .note.GNU-stack,"",@progbits
