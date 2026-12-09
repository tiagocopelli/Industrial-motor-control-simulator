#ifndef CRC16_DESEMPENHO_H
#define CRC16_DESEMPENHO_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define CRC16_ITERACOES_DESEMPENHO 1000
#define CRC16_QUANTIDADE_TAMANHOS 4

typedef struct {
    size_t comprimento;
    double media_c, mediana_c, media_xtensa, mediana_xtensa;
} crc16_linha_desempenho_t;

typedef struct {
    int nucleo;
    crc16_linha_desempenho_t linhas[CRC16_QUANTIDADE_TAMANHOS];
} crc16_resultado_desempenho_t;

/* Chamar somente por uma tarefa fixada em um núcleo, com o PID parado.
 * Usa uma área de trabalho privada fixa; não é reentrante. Mantém as interrupções habilitadas. */
bool crc16_medir_desempenho(crc16_resultado_desempenho_t *resultado);

#endif
