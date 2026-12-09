#ifndef PID_H
#define PID_H

#include <stdbool.h>
#include <stdint.h>

#define PID_PERIODO_MS 20
#define PID_PRAZO_MEDICAO_MS 500
#define PID_KP_PADRAO 0.08f
#define PID_KI_PADRAO 0.12f
#define PID_KD_PADRAO 0.005f

/* Estado independente do hardware. O chamador deve serializar o acesso e fornecer
 * um relógio monotônico em milissegundos. Os ganhos usam porcentagem, RPM e segundos. */
typedef struct {
    float kp, ki, kd;
    float referencia, medicao, saida;
    double integral;
    float medicao_anterior;
    uint64_t instante_ultima_medicao_ms;
    bool medicao_valida, anterior_valida, habilitado;
} controlador_pid_t;

bool pid_inicializar(controlador_pid_t *pid, float kp, float ki, float kd);
bool pid_definir_ganhos(controlador_pid_t *pid, float kp, float ki, float kd);
bool pid_definir_referencia(controlador_pid_t *pid, float rpm);
bool pid_definir_medicao(controlador_pid_t *pid, float rpm, uint64_t agora_ms);
bool pid_iniciar(controlador_pid_t *pid, uint64_t agora_ms);
void pid_reiniciar(controlador_pid_t *pid);
void pid_parar(controlador_pid_t *pid);
void pid_verificar_prazo(controlador_pid_t *pid, uint64_t agora_ms);
float pid_atualizar(controlador_pid_t *pid, uint64_t agora_ms);

#endif
