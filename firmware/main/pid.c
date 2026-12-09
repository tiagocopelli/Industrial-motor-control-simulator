#include "pid.h"

#include <math.h>
#include <stddef.h>

static bool ganho_valido(float valor)
{
    return isfinite(valor) && valor >= 0.0f;
}

static bool rpm_valido(float valor)
{
    return isfinite(valor) && valor >= 0.0f && valor <= 3000.0f;
}

static double limitar(double valor, double minimo, double maximo)
{
    return valor < minimo ? minimo : (valor > maximo ? maximo : valor);
}

static void limpar_historico(controlador_pid_t *pid)
{
    pid->integral = 0.0;
    pid->saida = 0.0f;
    pid->medicao_anterior = 0.0f;
    pid->anterior_valida = false;
}

bool pid_inicializar(controlador_pid_t *pid, float kp, float ki, float kd)
{
    if (pid == NULL || !ganho_valido(kp) || !ganho_valido(ki) || !ganho_valido(kd)) {
        return false;
    }
    *pid = (controlador_pid_t){.kp = kp, .ki = ki, .kd = kd};
    return true;
}

bool pid_definir_ganhos(controlador_pid_t *pid, float kp, float ki, float kd)
{
    if (pid == NULL || !ganho_valido(kp) || !ganho_valido(ki) || !ganho_valido(kd)) {
        return false;
    }
    pid->kp = kp;
    pid->ki = ki;
    pid->kd = kd;
    limpar_historico(pid);
    return true;
}

bool pid_definir_referencia(controlador_pid_t *pid, float rpm)
{
    if (pid == NULL || !rpm_valido(rpm)) {
        return false;
    }
    pid->referencia = rpm;
    return true;
}

void pid_reiniciar(controlador_pid_t *pid)
{
    if (pid != NULL) {
        limpar_historico(pid);
        pid->habilitado = false;
    }
}

void pid_parar(controlador_pid_t *pid)
{
    pid_reiniciar(pid);
}

void pid_verificar_prazo(controlador_pid_t *pid, uint64_t agora_ms)
{
    if (pid != NULL && pid->medicao_valida &&
        (agora_ms < pid->instante_ultima_medicao_ms ||
         agora_ms - pid->instante_ultima_medicao_ms >= PID_PRAZO_MEDICAO_MS)) {
        pid_reiniciar(pid);
        pid->medicao_valida = false;
    }
}

bool pid_definir_medicao(controlador_pid_t *pid, float rpm, uint64_t agora_ms)
{
    if (pid == NULL || !rpm_valido(rpm) ||
        (pid->medicao_valida && agora_ms < pid->instante_ultima_medicao_ms)) {
        return false;
    }
    /* Bloquear a expiração antes de aceitar uma medição atrasada; nunca reiniciar implicitamente. */
    pid_verificar_prazo(pid, agora_ms);
    pid->medicao = rpm;
    pid->instante_ultima_medicao_ms = agora_ms;
    pid->medicao_valida = true;
    return true;
}

bool pid_iniciar(controlador_pid_t *pid, uint64_t agora_ms)
{
    if (pid == NULL) {
        return false;
    }
    pid_verificar_prazo(pid, agora_ms);
    if (!pid->medicao_valida) {
        return false;
    }
    if (!pid->habilitado) {
        limpar_historico(pid);
        pid->habilitado = true;
    }
    return true;
}

float pid_atualizar(controlador_pid_t *pid, uint64_t agora_ms)
{
    if (pid == NULL) {
        return 0.0f;
    }
    pid_verificar_prazo(pid, agora_ms);
    if (!pid->habilitado) {
        return 0.0f;
    }
    const double dt = PID_PERIODO_MS / 1000.0;
    const double error = (double)pid->referencia - pid->medicao;
    const double proportional = (double)pid->kp * error;
    const double derivative = pid->anterior_valida ?
        -(double)pid->kd * ((double)pid->medicao - pid->medicao_anterior) / dt : 0.0;
    const double increment = (double)pid->ki * error * dt;
    const double candidate = limitar(pid->integral + increment, -100.0, 100.0);
    const double proposed = proportional + candidate + derivative;
    /* A integração condicional impede o crescimento da integral para além dos limites.
     * Intermediários em double permanecem finitos mesmo com ganhos FLT_MAX. */
    if (!((proposed > 100.0 && increment > 0.0) ||
          (proposed < 0.0 && increment < 0.0))) {
        pid->integral = candidate;
    }
    pid->saida = (float)limitar(proportional + pid->integral + derivative, 0.0, 100.0);
    pid->medicao_anterior = pid->medicao;
    pid->anterior_valida = true;
    return pid->saida;
}
