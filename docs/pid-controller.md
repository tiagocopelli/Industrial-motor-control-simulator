# Controlador PID discreto em C

O módulo pid.c/.h é independente do hardware. controlador_pid_t conserva os
ganhos, referência, medição, integral, histórico derivativo, saída e prazo.
O chamador serializa o acesso e fornece um relógio monotônico em milissegundos.

## Cálculo

~~~text
erro = referência - medição
P = Kp * erro
I_candidato = I_anterior + Ki * erro * dt
D = -Kd * (medição - medição_anterior) / dt
saída = limitar(P + I + D, 0, 100)
~~~

Período nominal 20 ms; referência e medição em 0–3000 RPM; saída de 0 a 100%.
A derivada sobre a medição reduz o salto causado por mudança de referência.
Sem histórico válido, a primeira derivada é zero. A integração condicional
evita acúmulo no sentido da saturação e permite descarregamento. Intermediários
double continuam finitos mesmo para ganhos float grandes.

Os ganhos padrão 0.08 / 0.12 / 0.005 são provisórios para uma planta virtual.
A tradução não alterou a matemática ou realizou nova sintonia.

## API

~~~c
bool pid_inicializar(controlador_pid_t *pid, float kp, float ki, float kd);
bool pid_definir_ganhos(controlador_pid_t *pid, float kp, float ki, float kd);
bool pid_definir_referencia(controlador_pid_t *pid, float rpm);
bool pid_definir_medicao(controlador_pid_t *pid, float rpm, uint64_t agora_ms);
bool pid_iniciar(controlador_pid_t *pid, uint64_t agora_ms);
void pid_reiniciar(controlador_pid_t *pid);
void pid_parar(controlador_pid_t *pid);
void pid_verificar_prazo(controlador_pid_t *pid, uint64_t agora_ms);
float pid_atualizar(controlador_pid_t *pid, uint64_t agora_ms);
~~~

Inicialização desativada, referência e saída zero. Ganhos negativos, NaN e
infinito são inválidos. Entradas rejeitadas não modificam o estado.
Reconfigurar ganhos limpa o histórico. PARAR zera imediatamente a saída e
reinicia integral/derivada. Um novo início limpa o histórico, exceto se já ativo.

## Expiração e FreeRTOS

Sem medição válida por 500 ms, o controle é bloqueado e a saída zerada.
Uma medição tardia reconhece a expiração antes de atualizar a informação e
nunca reinicia implicitamente. Um relógio regressivo também provoca parada segura.
A tarefa usa vTaskDelayUntil, prioridade maior que a serial e mutex no estado
compartilhado. Não existe PWM físico. O computador acrescenta proteção de 400 ms.

~~~powershell
gcc -std=c11 -Wall -Wextra -Werror -Ifirmware/main tests/test_pid.c firmware/main/pid.c -lm -o tests/test_pid.exe
.\tests\test_pid.exe
python tests/test_pid_serial.py COM11 --depurar
~~~

Cobertura: erro zero, P/I/D, saturação superior/inferior, proteção integral,
reinício, início/parada repetidos, parâmetros inválidos, relógio regressivo,
expiração, recuperação explícita e consistência concorrente. O total físico
de respostas varia com as renovações temporais necessárias, não com remoção de casos.
