#ifndef CRC16_H
#define CRC16_H

#include <stddef.h>
#include <stdint.h>

/* CRC-16/MODBUS: início FFFF, polinômio refletido A001 e XOR final 0000.
 * dados só pode ser NULL quando comprimento é zero. Não há exigência de alinhamento. */
uint16_t crc16_modbus_c(const uint8_t *dados, size_t comprimento);
uint16_t crc16_modbus_xtensa(const uint8_t *dados, size_t comprimento);

typedef struct {
    unsigned vetores;
    unsigned falhas;
    unsigned implementacoes;
    uint32_t resumo;
} crc16_resultado_teste_t;

/* Implementado em tests/test_crc16.c e compartilhado pelos testes no computador e pelo firmware.
 * A compilação embarcada cede processamento entre grupos limitados de vetores. */
crc16_resultado_teste_t crc16_executar_testes(void);

#endif
