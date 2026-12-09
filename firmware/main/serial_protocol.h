#ifndef PROTOCOLO_SERIAL_H
#define PROTOCOLO_SERIAL_H

#include "esp_err.h"

#define PROTOCOLO_SERIAL_VERSAO "0.5.0"
#define PROTOCOLO_SERIAL_MAX_COMANDO 64

/* Instalar a UART0 e iniciar as tarefas de comandos e PID. Chamar uma única vez. */
esp_err_t protocolo_serial_iniciar(void);

#endif
