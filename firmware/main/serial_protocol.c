#include "serial_protocol.h"

#include <stdbool.h>
#include <errno.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "driver/uart.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "freertos/semphr.h"
#include "esp_timer.h"
#include "pid.h"
#include "crc16.h"
#include "crc16_benchmark.h"

#define UART_PROTOCOLO UART_NUM_0
#define UART_TAMANHO_RX 1024
#define UART_TAMANHO_LEITURA 128

/* Todo acesso ao controlador é serializado; as respostas UART são enviadas fora da trava. */
static controlador_pid_t controlador;
static SemaphoreHandle_t mutex_estado;
static SemaphoreHandle_t mutex_tx_uart;
static TaskHandle_t tarefa_crc;
/* Protegido por mutex_estado: 0=ocioso, 1=autoteste e 2=medição de desempenho. */
static int trabalho_crc;
static bool iniciado;

static uint64_t agora_ms(void)
{
    return (uint64_t)esp_timer_get_time() / 1000;
}

static void tarefa_controle(void *argumento)
{
    (void)argumento;
    TickType_t despertar = xTaskGetTickCount();
    for (;;) {
        vTaskDelayUntil(&despertar, pdMS_TO_TICKS(PID_PERIODO_MS));
        xSemaphoreTake(mutex_estado, portMAX_DELAY);
        pid_atualizar(&controlador, agora_ms());
        xSemaphoreGive(mutex_estado);
    }
}

/* Somente sintaxe decimal, com expoente decimal opcional. Não são aceitos espaços,
 * sinal na mantissa, valores hexadecimais, NaN ou infinito. */
static bool interpretar_ganho(const char *texto, float *ganho)
{
    const char *cursor = texto;
    if (*cursor < '0' || *cursor > '9') {
        return false;
    }
    while (*cursor >= '0' && *cursor <= '9') { ++cursor; }
    if (*cursor == '.') {
        ++cursor;
        if (*cursor < '0' || *cursor > '9') { return false; }
        while (*cursor >= '0' && *cursor <= '9') { ++cursor; }
    }
    if (*cursor == 'e' || *cursor == 'E') {
        ++cursor;
        if (*cursor == '+' || *cursor == '-') { ++cursor; }
        if (*cursor < '0' || *cursor > '9') { return false; }
        while (*cursor >= '0' && *cursor <= '9') { ++cursor; }
    }
    if (*cursor != '\0') { return false; }
    errno = 0;
    char *end;
    float valor = strtof(texto, &end);
    if (errno == ERANGE || *end != '\0' || !isfinite(valor) || valor < 0.0f) {
        return false;
    }
    *ganho = valor;
    return true;
}

static bool interpretar_ganhos(const char *texto, float ganhos[3])
{
    char copy[PROTOCOLO_SERIAL_MAX_COMANDO + 1];
    if (strlen(texto) >= sizeof(copy)) { return false; }
    strcpy(copy, texto);
    char *part = copy;
    for (int i = 0; i < 3; ++i) {
        char *comma = strchr(part, ',');
        if ((i < 2 && comma == NULL) || (i == 2 && comma != NULL)) {
            return false;
        }
        if (comma != NULL) { *comma = '\0'; }
        if (!interpretar_ganho(part, &ganhos[i])) { return false; }
        if (comma != NULL) { part = comma + 1; }
    }
    return true;
}

static void enviar_resposta(const char *resposta)
{
    xSemaphoreTake(mutex_tx_uart, portMAX_DELAY);
    uart_write_bytes(UART_PROTOCOLO, resposta, strlen(resposta));
    uart_write_bytes(UART_PROTOCOLO, "\n", 1);
    xSemaphoreGive(mutex_tx_uart);
}

static void concluir_trabalho_crc(const char *resposta)
{
    /* O cálculo terminou; o PID pode ser iniciado novamente com segurança. */
    xSemaphoreTake(mutex_estado, portMAX_DELAY);
    trabalho_crc = 0;
    xSemaphoreGive(mutex_estado);
    enviar_resposta(resposta);
}

static void trabalhador_crc(void *argumento)
{
    (void)argumento;
    char resposta[384];
    for (;;) {
        ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
        xSemaphoreTake(mutex_estado, portMAX_DELAY);
        int job = trabalho_crc;
        xSemaphoreGive(mutex_estado);
        if (job == 1) {
            crc16_resultado_teste_t resultado = crc16_executar_testes();
            snprintf(resposta, sizeof(resposta),
                     "CRC16_TESTAR:%s,VETORES=%u,IMPLEMENTACOES=%u,FALHAS=%u,RESUMO=%08lX",
                     resultado.falhas ? "FALHOU" : "APROVADO", resultado.vetores,
                     resultado.implementacoes, resultado.falhas, (unsigned long)resultado.resumo);
            concluir_trabalho_crc(resposta);
        } else if (job == 2) {
            crc16_resultado_desempenho_t resultado;
            if (!crc16_medir_desempenho(&resultado)) {
                concluir_trabalho_crc("CRC16_DESEMPENHO:ERRO");
                continue;
            }
            for (unsigned i = 0; i < CRC16_QUANTIDADE_TAMANHOS; ++i) {
                const crc16_linha_desempenho_t *r = &resultado.linhas[i];
                snprintf(resposta, sizeof(resposta),
                         "CRC16_DESEMPENHO:TAMANHO=%u,MEDIA_C=%.2f,MEDIANA_C=%.2f,"
                         "MEDIA_XTENSA=%.2f,MEDIANA_XTENSA=%.2f,CICLOS_BYTE_C=%.4f,CICLOS_BYTE_XTENSA=%.4f,"
                         "MEDIANA_CICLOS_BYTE_C=%.4f,MEDIANA_CICLOS_BYTE_XTENSA=%.4f,RAZAO=%.4f,RAZAO_MEDIANAS=%.4f",
                         (unsigned)r->comprimento, r->media_c, r->mediana_c, r->media_xtensa,
                         r->mediana_xtensa, r->media_c / r->comprimento, r->media_xtensa / r->comprimento,
                         r->mediana_c / r->comprimento, r->mediana_xtensa / r->comprimento,
                         r->media_xtensa > 0 ? r->media_c / r->media_xtensa : 0,
                         r->mediana_xtensa > 0 ? r->mediana_c / r->mediana_xtensa : 0);
                enviar_resposta(resposta);
            }
            snprintf(resposta, sizeof(resposta), "CRC16_DESEMPENHO:FIM,NUCLEO=%d,ITERACOES=%d",
                     resultado.nucleo, CRC16_ITERACOES_DESEMPENHO);
            concluir_trabalho_crc(resposta);
        }
    }
}

static bool interpretar_rpm(const char *texto, unsigned int *rpm)
{
    unsigned int valor = 0;
    if (*texto == '\0') {
        return false;
    }
    for (; *texto != '\0'; ++texto) {
        if (*texto < '0' || *texto > '9') {
            return false;
        }
        valor = valor * 10 + (unsigned int)(*texto - '0');
        /* Verificar cada algarismo antes que uma multiplicação posterior possa estourar. */
        if (valor > 3000) {
            return false;
        }
    }
    *rpm = valor;
    return true;
}

static void processar_comando(const char *comando)
{
    char resposta[512];
    const char *rotulo = NULL;
    size_t comprimento_prefixo = 0;
    bool usar_c = false;
    if (strncmp(comando, "CRC16:", sizeof("CRC16:") - 1) == 0) {
        rotulo = "CRC16";
        comprimento_prefixo = 6;
    } else if (strncmp(comando, "CRC16_C:", sizeof("CRC16_C:") - 1) == 0) {
        rotulo = "CRC16_C";
        comprimento_prefixo = 8;
        usar_c = true;
    } else if (strncmp(comando, "CRC16_XTENSA:", sizeof("CRC16_XTENSA:") - 1) == 0) {
        rotulo = "CRC16_XTENSA";
        comprimento_prefixo = sizeof("CRC16_XTENSA:") - 1;
    }
    if (rotulo != NULL) {
        const uint8_t *dados = (const uint8_t *)comando + comprimento_prefixo;
        size_t comprimento = strlen(comando + comprimento_prefixo);
        uint16_t crc = usar_c ? crc16_modbus_c(dados, comprimento) : crc16_modbus_xtensa(dados, comprimento);
        snprintf(resposta, sizeof(resposta), "%s:%04X", rotulo, (unsigned)crc);
        enviar_resposta(resposta);
        return;
    }
    bool notificar_trabalhador_crc = false;
    xSemaphoreTake(mutex_estado, portMAX_DELAY);
    if (strcmp(comando, "TESTAR") == 0) {
        strcpy(resposta, "PRONTO");
    } else if (strcmp(comando, "VERSAO") == 0) {
        strcpy(resposta, "VERSAO:" PROTOCOLO_SERIAL_VERSAO);
    } else if (strcmp(comando, "INICIAR") == 0) {
        strcpy(resposta, trabalho_crc != 0 ? "ERRO:CRC16_OCUPADO" : pid_iniciar(&controlador, agora_ms()) ?
               "OK:INICIAR" : "ERRO:MEDICAO_EXPIRADA");
    } else if (strcmp(comando, "PARAR") == 0) {
        pid_parar(&controlador);
        strcpy(resposta, "OK:PARAR");
    } else if (strncmp(comando, "DEFINIR_RPM:", sizeof("DEFINIR_RPM:") - 1) == 0) {
        unsigned int rpm;
        if (!interpretar_rpm(comando + (sizeof("DEFINIR_RPM:") - 1), &rpm)) {
            strcpy(resposta, "ERRO:RPM_INVALIDO");
        } else {
            pid_definir_referencia(&controlador, rpm);
            snprintf(resposta, sizeof(resposta), "OK:%u", rpm);
        }
    } else if (strcmp(comando, "ESTADO") == 0) {
        pid_verificar_prazo(&controlador, agora_ms());
        snprintf(resposta, sizeof(resposta), "ESTADO:%s,%u",
                 controlador.habilitado ? "EM_EXECUCAO" : "PARADO", (unsigned)controlador.referencia);
    } else if (strncmp(comando, "DEFINIR_PID:", sizeof("DEFINIR_PID:") - 1) == 0) {
        float ganhos[3];
        if (!interpretar_ganhos(comando + (sizeof("DEFINIR_PID:") - 1), ganhos)) {
            strcpy(resposta, "ERRO:PID_INVALIDO");
        } else {
            pid_definir_ganhos(&controlador, ganhos[0], ganhos[1], ganhos[2]);
            strcpy(resposta, "OK:DEFINIR_PID");
        }
    } else if (strcmp(comando, "LER_PID") == 0) {
        snprintf(resposta, sizeof(resposta), "PID:%.9g,%.9g,%.9g",
                 (double)controlador.kp, (double)controlador.ki, (double)controlador.kd);
    } else if (strncmp(comando, "MEDICAO:", sizeof("MEDICAO:") - 1) == 0) {
        unsigned int rpm;
        if (!interpretar_rpm(comando + (sizeof("MEDICAO:") - 1), &rpm)) {
            strcpy(resposta, "ERRO:MEDICAO_INVALIDA");
        } else {
            pid_definir_medicao(&controlador, rpm, agora_ms());
            snprintf(resposta, sizeof(resposta), "OK:MEDICAO:%u", rpm);
        }
    } else if (strcmp(comando, "LER_SAIDA") == 0) {
        pid_verificar_prazo(&controlador, agora_ms());
        snprintf(resposta, sizeof(resposta), "SAIDA:%.3f", (double)controlador.saida);
    } else if (strcmp(comando, "REINICIAR_PID") == 0) {
        pid_reiniciar(&controlador);
        strcpy(resposta, "OK:REINICIAR_PID");
    } else if (strcmp(comando, "TELEMETRIA") == 0) {
        pid_verificar_prazo(&controlador, agora_ms());
        snprintf(resposta, sizeof(resposta), "TELEMETRIA:%s,%u,%u,%.3f",
                 controlador.habilitado ? "EM_EXECUCAO" : "PARADO",
                 (unsigned)controlador.referencia, (unsigned)controlador.medicao,
                 (double)controlador.saida);
    } else if (strcmp(comando, "CRC16_TESTAR") == 0 || strcmp(comando, "CRC16_DESEMPENHO") == 0) {
        pid_verificar_prazo(&controlador, agora_ms());
        if (controlador.habilitado) {
            strcpy(resposta, "ERRO:CONTROLADOR_EM_EXECUCAO");
        } else if (trabalho_crc != 0) {
            strcpy(resposta, "ERRO:CRC16_OCUPADO");
        } else {
            trabalho_crc = strcmp(comando, "CRC16_TESTAR") == 0 ? 1 : 2;
            strcpy(resposta, trabalho_crc == 1 ? "CRC16_TESTAR:INICIO" :
                   "CRC16_DESEMPENHO:INICIO,ITERACOES=1000,NUCLEO=0");
            notificar_trabalhador_crc = true;
        }
    } else if (strcmp(comando, "AJUDA") == 0) {
        strcpy(resposta, "COMANDOS:TESTAR,VERSAO,INICIAR,PARAR,DEFINIR_RPM:<0-3000>,ESTADO,AJUDA,"
               "DEFINIR_PID:<Kp>,<Ki>,<Kd>,LER_PID,MEDICAO:<0-3000>,LER_SAIDA,REINICIAR_PID,TELEMETRIA,"
               "CRC16:<text>,CRC16_C:<text>,CRC16_XTENSA:<text>,CRC16_TESTAR,CRC16_DESEMPENHO");
    } else {
        strcpy(resposta, "ERRO:COMANDO_DESCONHECIDO");
    }
    xSemaphoreGive(mutex_estado);
    enviar_resposta(resposta);
    if (notificar_trabalhador_crc) { xTaskNotifyGive(tarefa_crc); }
}

static void tarefa_serial(void *argumento)
{
    (void)argumento;
    /* Um byte extra permite o sufixo CR em um comando de comprimento máximo. */
    char line[PROTOCOLO_SERIAL_MAX_COMANDO + 2];
    uint8_t bloco[UART_TAMANHO_LEITURA];
    size_t comprimento = 0;
    bool muito_longo = false;
    bool ascii_invalido = false;

    for (;;) {
        /* uart_read_bytes espera o comprimento solicitado, não uma linha completa.
         * Aguardar apenas um byte e drenar os bytes já enfileirados sem nova espera.
         * Um comando curto nunca deve aguardar o preenchimento de 128 bytes.
         * O analisador limitado abaixo conserva fragmentos entre as leituras. */
        int quantidade = uart_read_bytes(UART_PROTOCOLO, bloco, 1, portMAX_DELAY);
        if (quantidade <= 0) {
            /* Recuo defensivo diante de erro inesperado do driver; nunca aguardar em laço ocupado. */
            vTaskDelay(1);
            continue;
        }
        size_t enfileirados = 0;
        if (uart_get_buffered_data_len(UART_PROTOCOLO, &enfileirados) == ESP_OK && enfileirados > 0) {
            if (enfileirados > sizeof(bloco) - 1) {
                enfileirados = sizeof(bloco) - 1;
            }
            int adicionais = uart_read_bytes(UART_PROTOCOLO, bloco + 1, enfileirados, 0);
            if (adicionais > 0) {
                quantidade += adicionais;
            }
        }
        for (int i = 0; i < quantidade; ++i) {
            uint8_t byte = bloco[i];
            if (byte == '\n') {
                if (comprimento > 0 && line[comprimento - 1] == '\r') {
                    --comprimento;
                }
                if (muito_longo || comprimento > PROTOCOLO_SERIAL_MAX_COMANDO) {
                    enviar_resposta("ERRO:COMANDO_MUITO_LONGO");
                } else if (ascii_invalido || memchr(line, '\r', comprimento) != NULL) {
                    enviar_resposta("ERRO:COMANDO_DESCONHECIDO");
                } else {
                    line[comprimento] = '\0';
                    processar_comando(line);
                }
                comprimento = 0;
                muito_longo = false;
                ascii_invalido = false;
            } else if (!muito_longo) {
                if (comprimento == sizeof(line) - 1) {
                    /* Descartar até LF; nunca executar um comando truncado. */
                    muito_longo = true;
                } else {
                    if ((byte < 0x20 && byte != '\r') || byte > 0x7e) {
                        ascii_invalido = true;
                    }
                    line[comprimento++] = (char)byte;
                }
            }
        }
    }
}

esp_err_t protocolo_serial_iniciar(void)
{
    if (iniciado) {
        return ESP_ERR_INVALID_STATE;
    }
    const uart_config_t config = {
        .baud_rate = 115200,
        .data_bits = UART_DATA_8_BITS,
        .parity = UART_PARITY_DISABLE,
        .stop_bits = UART_STOP_BITS_1,
        .flow_ctrl = UART_HW_FLOWCTRL_DISABLE,
        .source_clk = UART_SCLK_DEFAULT,
    };
    esp_err_t erro = uart_param_config(UART_PROTOCOLO, &config);
    if (erro != ESP_OK) {
        return erro;
    }
    erro = uart_set_pin(UART_PROTOCOLO, 1, 3, UART_PIN_NO_CHANGE, UART_PIN_NO_CHANGE);
    if (erro != ESP_OK) {
        return erro;
    }
    erro = uart_driver_install(UART_PROTOCOLO, UART_TAMANHO_RX, 0, 0, NULL, 0);
    if (erro != ESP_OK) {
        return erro;
    }
    mutex_estado = xSemaphoreCreateMutex();
    if (mutex_estado == NULL) {
        uart_driver_delete(UART_PROTOCOLO);
        return ESP_ERR_NO_MEM;
    }
    mutex_tx_uart = xSemaphoreCreateMutex();
    if (mutex_tx_uart == NULL) {
        vSemaphoreDelete(mutex_estado);
        uart_driver_delete(UART_PROTOCOLO);
        return ESP_ERR_NO_MEM;
    }
    pid_inicializar(&controlador, PID_KP_PADRAO, PID_KI_PADRAO, PID_KD_PADRAO);
    TaskHandle_t control_handle;
    if (xTaskCreate(tarefa_controle, "pid_control", 4096, NULL, 6, &control_handle) != pdPASS) {
        vSemaphoreDelete(mutex_tx_uart);
        vSemaphoreDelete(mutex_estado);
        uart_driver_delete(UART_PROTOCOLO);
        return ESP_ERR_NO_MEM;
    }
    if (xTaskCreatePinnedToCore(trabalhador_crc, "crc_worker", 6144, NULL, 2,
                               &tarefa_crc, 0) != pdPASS) {
        vTaskDelete(control_handle);
        vSemaphoreDelete(mutex_tx_uart);
        vSemaphoreDelete(mutex_estado);
        uart_driver_delete(UART_PROTOCOLO);
        return ESP_ERR_NO_MEM;
    }
    if (xTaskCreate(tarefa_serial, "serial_protocol", 4096, NULL, 5, NULL) != pdPASS) {
        vTaskDelete(tarefa_crc);
        vTaskDelete(control_handle);
        vSemaphoreDelete(mutex_tx_uart);
        vSemaphoreDelete(mutex_estado);
        uart_driver_delete(UART_PROTOCOLO);
        return ESP_ERR_NO_MEM;
    }
    iniciado = true;
    return ESP_OK;
}
