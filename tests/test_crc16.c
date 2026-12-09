#include "crc16.h"

#include <stdalign.h>
#include <stdio.h>
#include <string.h>

#ifdef CRC16_EMBARCADO
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#endif

/* Referência independente com polinômio não refletido: refletir cada byte de entrada,
 * deslocar à esquerda com 8005 e refletir o resultado de 16 bits. */
static uint16_t refletir(uint16_t valor, unsigned bits)
{
    uint16_t resultado = 0;
    for (unsigned i = 0; i < bits; ++i) {
        resultado = (uint16_t)((resultado << 1) | (valor & 1));
        valor >>= 1;
    }
    return resultado;
}

static uint16_t referencia(const uint8_t *dados, size_t comprimento)
{
    uint16_t crc = 0xffff;
    for (size_t i = 0; i < comprimento; ++i) {
        crc ^= (uint16_t)(refletir(dados[i], 8) << 8);
        for (unsigned bit = 0; bit < 8; ++bit) {
            crc = (uint16_t)((crc << 1) ^ ((crc & 0x8000) ? 0x8005 : 0));
        }
    }
    return refletir(crc, 16);
}

static void resumir_valor(crc16_resultado_teste_t *resultado, uint16_t crc)
{
    resultado->resumo = (resultado->resumo ^ (crc & 0xff)) * UINT32_C(16777619);
    resultado->resumo = (resultado->resumo ^ (crc >> 8)) * UINT32_C(16777619);
}

static void verificar(crc16_resultado_teste_t *resultado, const uint8_t *dados, size_t comprimento,
                  uint16_t esperado)
{
    uint16_t obtido = crc16_modbus_c(dados, comprimento);
    resultado->falhas += obtido != esperado;
    resumir_valor(resultado, obtido);
#ifdef CRC16_COM_XTENSA
    obtido = crc16_modbus_xtensa(dados, comprimento);
    resultado->falhas += obtido != esperado;
    resumir_valor(resultado, obtido);
#endif
    ++resultado->vetores;
#ifdef CRC16_EMBARCADO
    if (resultado->vetores % 8 == 0) {
        vTaskDelay(1); /* Limitar os lotes de autoteste; nunca mascarar as interrupções. */
    }
#endif
}

crc16_resultado_teste_t crc16_executar_testes(void)
{
    crc16_resultado_teste_t resultado = {.implementacoes = 1, .resumo = UINT32_C(2166136261)};
#ifdef CRC16_COM_XTENSA
    resultado.implementacoes = 2;
#endif
    verificar(&resultado, NULL, 0, 0xffff);
    verificar(&resultado, (const uint8_t *)"123456789", 9, 0x4b37);
    const uint8_t zero = 0, ones = 0xff;
    verificar(&resultado, &zero, 1, 0x40bf);
    verificar(&resultado, &ones, 1, 0x00ff);
    for (unsigned byte = 0; byte < 256; ++byte) {
        uint8_t valor = (uint8_t)byte;
        verificar(&resultado, &valor, 1, referencia(&valor, 1));
    }
    alignas(4) uint8_t storage[1028];
    uint32_t seed = UINT32_C(0x13579bdf);
    for (size_t i = 0; i < sizeof(storage); ++i) {
        seed = seed * UINT32_C(1664525) + UINT32_C(1013904223);
        storage[i] = (uint8_t)(seed >> 24);
    }
    const size_t lengths[] = {0, 1, 2, 3, 7, 8, 15, 16, 31, 32, 63, 64,
                              127, 128, 255, 256, 511, 512, 1024};
    for (unsigned offset = 0; offset < 4; ++offset) {
        for (unsigned i = 0; i < sizeof(lengths) / sizeof(lengths[0]); ++i) {
            verificar(&resultado, storage + offset, lengths[i], referencia(storage + offset, lengths[i]));
        }
    }
    return resultado;
}

#ifndef CRC16_EMBARCADO
/* O modo de fluxo permite validar o C real com uma referência Python, mesmo
 * quando o compilador e o Python usam tamanhos de ponteiro diferentes, como GCC Win32. */
static int de_hexadecimal(char valor)
{
    if (valor >= '0' && valor <= '9') { return valor - '0'; }
    if (valor >= 'A' && valor <= 'F') { return valor - 'A' + 10; }
    return -1;
}

static int fluxo_vetores(void)
{
    char line[4110];
    alignas(4) uint8_t dados[2052];
    while (fgets(line, sizeof(line), stdin) != NULL) {
        size_t n = strcspn(line, "\r\n");
        if (n < 2 || line[0] < '0' || line[0] > '3' || line[1] != ':' ||
            (n - 2) % 2 != 0 || (n - 2) / 2 > 2048) { return 2; }
        unsigned offset = (unsigned)(line[0] - '0');
        size_t comprimento = (n - 2) / 2;
        for (size_t i = 0; i < comprimento; ++i) {
            int maximo = de_hexadecimal(line[2 + i * 2]), minimo = de_hexadecimal(line[3 + i * 2]);
            if (maximo < 0 || minimo < 0) { return 2; }
            dados[offset + i] = (uint8_t)((maximo << 4) | minimo);
        }
        printf("%04X\n", (unsigned)crc16_modbus_c(dados + offset, comprimento));
    }
    return ferror(stdin) ? 2 : 0;
}

int main(int argc, char **argv)
{
    if (argc == 2 && strcmp(argv[1], "--stream") == 0) { return fluxo_vetores(); }
    if (argc != 1) { return 2; }
    crc16_resultado_teste_t resultado = crc16_executar_testes();
    printf("CRC16_TESTAR:%s,VETORES=%u,IMPLEMENTACOES=%u,FALHAS=%u,RESUMO=%08lX\n",
           resultado.falhas ? "FALHOU" : "APROVADO", resultado.vetores,
           resultado.implementacoes, resultado.falhas, (unsigned long)resultado.resumo);
    return resultado.falhas ? 1 : 0;
}
#endif
