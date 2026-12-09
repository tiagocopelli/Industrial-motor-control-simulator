/* Testes no computador: gcc -std=c11 -Wall -Wextra -Werror -Ifirmware/main
 * tests/test_pid.c firmware/main/pid.c -lm -o tests/test_pid.exe */
#include "pid.h"
#include <assert.h>
#include <float.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static void conferir_proximidade(float obtido, float esperado)
{
    assert(fabsf(obtido - esperado) < 0.001f);
}

static controlador_pid_t ativar(float kp, float ki, float kd, float sp, float fb)
{
    controlador_pid_t p;
    assert(pid_inicializar(&p, kp, ki, kd));
    assert(!p.habilitado && p.saida == 0 && !p.medicao_valida);
    assert(!pid_iniciar(&p, 0));
    assert(pid_definir_referencia(&p, sp));
    assert(pid_definir_medicao(&p, fb, 0));
    assert(pid_iniciar(&p, 0));
    return p;
}

static void testar_acoes(void)
{
    controlador_pid_t p = ativar(.08f, .12f, .005f, 1000, 1000);
    conferir_proximidade(pid_atualizar(&p, 20), 0);
    p = ativar(.1f, 0, 0, 1500, 1000);
    conferir_proximidade(pid_atualizar(&p, 20), 50);
    assert(pid_definir_referencia(&p, 0));
    conferir_proximidade(pid_atualizar(&p, 40), 0);
    p = ativar(0, .1f, 0, 1100, 1000);
    conferir_proximidade(pid_atualizar(&p, 20), .2f);
    conferir_proximidade(pid_atualizar(&p, 40), .4f);
    /* A contribuição proporcional positiva permite observar os dois sinais da derivada. */
    p = ativar(.1f, 0, .01f, 1500, 1000);
    conferir_proximidade(pid_atualizar(&p, 20), 50);
    assert(pid_definir_medicao(&p, 990, 40));
    conferir_proximidade(pid_atualizar(&p, 40), 56);
    assert(pid_definir_medicao(&p, 1000, 60));
    conferir_proximidade(pid_atualizar(&p, 60), 45);
    assert(pid_definir_referencia(&p, 1600));
    conferir_proximidade(pid_atualizar(&p, 80), 60); /* Sem salto derivativo causado pela referência. */
}

static void testar_saturacao_e_integral(void)
{
    controlador_pid_t p = ativar(1, 1, 0, 3000, 0);
    for (unsigned t = 20; t <= 2000; t += 20) {
        assert(pid_definir_medicao(&p, 0, t));
        conferir_proximidade(pid_atualizar(&p, t), 100);
        assert(p.integral == 0);
    }
    assert(pid_definir_referencia(&p, 0));
    conferir_proximidade(pid_atualizar(&p, 2020), 0); /* Sem acúmulo indevido da integral. */
    assert(pid_definir_referencia(&p, 1));
    conferir_proximidade(pid_atualizar(&p, 2040), 1.02f);
    p = ativar(1, 1, 0, 0, 3000);
    for (unsigned t = 20; t <= 1000; t += 20) {
        assert(pid_definir_medicao(&p, 3000, t));
        conferir_proximidade(pid_atualizar(&p, t), 0);
        assert(p.integral == 0); /* Sem acúmulo integral abaixo do limite inferior da saída. */
    }
    p = ativar(0, 1, 0, 100, 0);
    for (unsigned t = 20; t <= 2000; t += 20) {
        assert(pid_definir_medicao(&p, 0, t));
        pid_atualizar(&p, t);
    }
    conferir_proximidade(p.saida, 100);
    assert(p.integral <= 100);
    assert(pid_definir_referencia(&p, 0));
    assert(pid_definir_medicao(&p, 100, 2020));
    conferir_proximidade(pid_atualizar(&p, 2020), 98); /* A integral descarrega. */
    p = ativar(FLT_MAX, FLT_MAX, FLT_MAX, 3000, 0);
    conferir_proximidade(pid_atualizar(&p, 20), 100);
    assert(pid_definir_medicao(&p, 3000, 40));
    assert(isfinite(pid_atualizar(&p, 40)));
}

static void testar_ciclo_vida(void)
{
    controlador_pid_t p = ativar(0, 1, 0, 100, 0);
    conferir_proximidade(pid_atualizar(&p, 20), 2);
    assert(pid_iniciar(&p, 21));
    conferir_proximidade(pid_atualizar(&p, 40), 4); /* Repetir INICIAR preserva o histórico. */
    pid_parar(&p);
    assert(!p.habilitado && !p.anterior_valida && p.integral == 0);
    conferir_proximidade(p.saida, 0);
    assert(pid_iniciar(&p, 41));
    conferir_proximidade(pid_atualizar(&p, 60), 2);
    pid_reiniciar(&p);
    assert(!p.habilitado && !p.anterior_valida && p.integral == 0);
    conferir_proximidade(pid_atualizar(&p, 80), 0);
    assert(p.referencia == 100 && p.medicao == 0 && p.ki == 1);
    assert(pid_iniciar(&p, 100));
    assert(pid_definir_ganhos(&p, .1f, .2f, .3f));
    assert(p.habilitado && p.integral == 0 && p.saida == 0 && !p.anterior_valida);
}

static void testar_prazo(void)
{
    controlador_pid_t p = ativar(.1f, 0, 0, 100, 0);
    conferir_proximidade(pid_atualizar(&p, 499), 10);
    conferir_proximidade(pid_atualizar(&p, 500), 0);
    assert(!p.habilitado && !p.medicao_valida && !pid_iniciar(&p, 501));
    assert(pid_definir_medicao(&p, 0, 502));
    conferir_proximidade(pid_atualizar(&p, 520), 0); /* Uma medição não reinicia o controle. */
    assert(pid_iniciar(&p, 521));
    conferir_proximidade(pid_atualizar(&p, 540), 10);
    /* Uma medição atrasada deve bloquear a falha antes da próxima atualização periódica. */
    assert(pid_definir_medicao(&p, 0, 1002));
    assert(!p.habilitado && p.medicao_valida && p.saida == 0);
    assert(pid_iniciar(&p, 1003));
    assert(!pid_definir_medicao(&p, 0, 1001));
    pid_verificar_prazo(&p, 1001); /* Um relógio que retrocede provoca parada segura. */
    assert(!p.habilitado && !p.medicao_valida);
}

static void testar_invalidos(void)
{
    controlador_pid_t p = ativar(.1f, .2f, .3f, 1000, 900);
    pid_atualizar(&p, 20);
    const float bad[] = {-1, NAN, INFINITY, -INFINITY};
    for (unsigned i = 0; i < sizeof(bad) / sizeof(bad[0]); ++i) {
        controlador_pid_t before = p;
        assert(!pid_definir_ganhos(&p, bad[i], 0, 0));
        assert(!pid_definir_ganhos(&p, 0, bad[i], 0));
        assert(!pid_definir_ganhos(&p, 0, 0, bad[i]));
        assert(!pid_definir_referencia(&p, bad[i]));
        assert(!pid_definir_medicao(&p, bad[i], 400));
        assert(!pid_inicializar(&p, bad[i], 0, 0));
        assert(memcmp(&before, &p, sizeof(p)) == 0);
    }
    assert(!pid_definir_referencia(&p, 3001));
    assert(!pid_definir_medicao(&p, 3001, 400));
    assert(!pid_iniciar(&p, 500)); /* Uma medição inválida não renova o prazo. */
    assert(pid_definir_referencia(&p, 3000));
    assert(pid_definir_medicao(&p, 3000, 501));
    assert(!pid_inicializar(NULL, 0, 0, 0));
    assert(!pid_definir_ganhos(NULL, 0, 0, 0));
    assert(!pid_definir_referencia(NULL, 0));
    assert(!pid_definir_medicao(NULL, 0, 0));
    assert(!pid_iniciar(NULL, 0));
    pid_reiniciar(NULL);
    pid_parar(NULL);
    pid_verificar_prazo(NULL, 0);
    conferir_proximidade(pid_atualizar(NULL, 0), 0);
}

int main(void)
{
    testar_acoes();
    testar_saturacao_e_integral();
    testar_ciclo_vida();
    testar_prazo();
    testar_invalidos();
    puts("Testes unitarios PID aprovados.");
    return 0;
}
