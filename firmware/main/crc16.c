#include "crc16.h"

/* Manter uma função realmente chamável para comparar desempenho e inspecionar o código desmontado. */
__attribute__((noinline))
uint16_t crc16_modbus_c(const uint8_t *dados, size_t comprimento)
{
    uint16_t crc = 0xffff;
    for (size_t i = 0; i < comprimento; ++i) {
        crc ^= dados[i];
        for (unsigned bit = 0; bit < 8; ++bit) {
            crc = (uint16_t)((crc >> 1) ^ ((crc & 1) ? 0xa001 : 0));
        }
    }
    return crc;
}
