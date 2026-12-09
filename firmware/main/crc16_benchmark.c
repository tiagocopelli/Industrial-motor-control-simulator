#include "crc16_benchmark.h"
#include "crc16.h"

#include <stdlib.h>
#include "esp_cpu.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

static uint8_t memoria[1024];
static uint32_t amostras[2][CRC16_ITERACOES_DESEMPENHO];
static volatile uint16_t destino_crc;

typedef uint16_t (*funcao_crc_t)(const uint8_t *, size_t);

/* As duas implementações têm o mesmo custo de chamada indireta e leitura do contador.
 * Este componente não usa LTO; os resultados são armazenados em uma variável volatile. */
__attribute__((noinline))
static uint32_t medir(funcao_crc_t funcao, size_t comprimento)
{
    __asm__ volatile ("" ::: "memory");
    uint32_t start = esp_cpu_get_cycle_count();
    uint16_t crc = funcao(memoria, comprimento);
    __asm__ volatile ("" ::: "memory");
    uint32_t elapsed = esp_cpu_get_cycle_count() - start;
    destino_crc = crc;
    return elapsed; /* A subtração sem sinal tolera uma volta do contador CCOUNT. */
}

static int comparar(const void *esquerda, const void *direita)
{
    uint32_t a = *(const uint32_t *)esquerda, b = *(const uint32_t *)direita;
    return (a > b) - (a < b);
}

static void resumir(uint32_t *valores, double *media, double *mediana)
{
    uint64_t soma = 0;
    for (unsigned i = 0; i < CRC16_ITERACOES_DESEMPENHO; ++i) {
        soma += valores[i];
    }
    *media = (double)soma / CRC16_ITERACOES_DESEMPENHO;
    qsort(valores, CRC16_ITERACOES_DESEMPENHO, sizeof(*valores), comparar);
    *mediana = ((double)valores[CRC16_ITERACOES_DESEMPENHO / 2 - 1] +
               valores[CRC16_ITERACOES_DESEMPENHO / 2]) / 2.0;
}

bool crc16_medir_desempenho(crc16_resultado_desempenho_t *resultado)
{
    if (resultado == NULL) { return false; }
    resultado->nucleo = xPortGetCoreID();
    uint32_t seed = UINT32_C(0x13579bdf);
    for (size_t i = 0; i < sizeof(memoria); ++i) {
        seed = seed * UINT32_C(1664525) + UINT32_C(1013904223);
        memoria[i] = (uint8_t)(seed >> 24);
    }
    const size_t lengths[] = {16, 64, 256, 1024};
    for (unsigned tamanho = 0; tamanho < CRC16_QUANTIDADE_TAMANHOS; ++tamanho) {
        size_t comprimento = lengths[tamanho];
        /* As duas rotinas recebem o mesmo conteúdo e utilizam caches de código e dados aquecidos. */
        for (unsigned i = 0; i < 32; ++i) {
            medir(crc16_modbus_c, comprimento);
            medir(crc16_modbus_xtensa, comprimento);
            if (i % 4 == 3) { vTaskDelay(1); }
        }
        for (unsigned i = 0; i < CRC16_ITERACOES_DESEMPENHO; ++i) {
            /* Alternar a ordem para reduzir o viés sistemático entre a primeira e a segunda chamada. */
            if (i % 2 == 0) {
                amostras[0][i] = medir(crc16_modbus_c, comprimento);
                amostras[1][i] = medir(crc16_modbus_xtensa, comprimento);
            } else {
                amostras[1][i] = medir(crc16_modbus_xtensa, comprimento);
                amostras[0][i] = medir(crc16_modbus_c, comprimento);
            }
            if (i % 4 == 3) { vTaskDelay(1); }
        }
        if (xPortGetCoreID() != resultado->nucleo) { return false; }
        crc16_linha_desempenho_t *row = &resultado->linhas[tamanho];
        row->comprimento = comprimento;
        resumir(amostras[0], &row->media_c, &row->mediana_c);
        vTaskDelay(1);
        resumir(amostras[1], &row->media_xtensa, &row->mediana_xtensa);
        vTaskDelay(1);
    }
    return true;
}
