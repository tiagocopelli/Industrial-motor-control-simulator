# Modelo DC e API Fortran

## Equações

~~~text
di/dt = (V - R*i - Ke*omega) / L
domega/dt = (Kt*i - b*omega - TL) / J
V = tensão_nominal * ciclo_ativo / 100
RPM = omega * 60 / (2*pi)
torque = Kt * i
~~~

Precisão real(c_double), ISO_C_BINDING. Parâmetros hipotéticos: 24 V, 2 ohms,
0,01 H, inércia 0,001 kg.m², atrito viscoso 0,0001 N.m.s/rad, Kt=0,07 N.m/A,
Ke=0,07 V.s/rad e carga inicial zero. Não representam um motor comercial validado.
O modelo não inclui atrito seco, aquecimento, saturação magnética, escovas ou
limites reais da eletrônica de potência. Corrente, torque e velocidade podem
ter sinal. Carga externa pode inverter a rotação em repouso; ciclo ativo zero
não equivale a freio mecânico. O HIL rejeita velocidade fora de 0–3000 RPM.

## RK4 e validação

O integrador independente usa período externo nominal de 20 ms e subpassos
máximos de 1 ms, reduzidos pela proteção h*||A||∞ <= 1. O intervalo externo
máximo é 1 s. Configurações muito rígidas ou trabalho excessivo são rejeitados.
Só se confirma o estado após todos os subpassos produzirem valores finitos.
Não se limita artificialmente corrente ou velocidade.

NaN, infinito, resistência/indutância/inércia não positivas, constantes não
positivas, tensão negativa e atrito negativo são inválidos. A carga pode ter
sinal, mas deve ser finita. Ciclo ativo em 0–100%. Reiniciar retorna corrente,
velocidade e tempo a zero, recuperando a carga inicial da configuração.

## API C 0.2.0

Uma instância por DLL; o chamador deve serializar o uso. BIND(C), Win64,
convenção C compatível com cdecl. int tem 32 bits; double, ponteiro e size_t,
64 bits. A estrutura possui 64 bytes e mantém esta ordem:

~~~c
typedef struct {
    double tensao_nominal, resistencia, indutancia, inercia;
    double atrito_viscoso, constante_torque, constante_fcem, torque_carga;
} parametros_motor_t;

int motor_inicializar(const parametros_motor_t *parametros);
int motor_reiniciar(void);
int motor_avancar(double ciclo_ativo_pct, double intervalo_s);
int motor_ler_rpm(double *valor);
int motor_ler_corrente(double *valor);
int motor_ler_torque(double *valor);
int motor_definir_carga(double torque_carga_nm);
int motor_ler_versao(char *memoria, size_t capacidade);
~~~

motor_inicializar(NULL) usa os padrões. Valores do passo e carga são passados
por valor; parâmetros e leituras usam ponteiros para memória válida.
A versão 0.2.0 é terminada por NUL e exige seis bytes. Somente esses oito
símbolos são exportados. Os nomes ingleses da DLL 0.1.0 foram substituídos;
a ordem/tamanho dos campos permanece compatível, mas os clientes devem atualizar os símbolos.

| Código | Significado |
| ---: | --- |
| 0 | Sucesso |
| 1 | Motor não inicializado |
| 2 | Argumento inválido ou ponteiro obrigatório nulo |
| 3 | Erro numérico ou resultado não finito |
| 4 | Memória da versão insuficiente |
| 5 | Limite de integração/subpassos excedido |

Leituras e integrações rejeitadas não substituem o estado válido anterior.

## Verificação

~~~text
omega_estável = (Kt*V - R*TL) / (Kt*Ke + R*b)
i_estável = (V - Ke*omega_estável) / R
~~~

Há 5378 verificações Fortran e 14 testes Python da DLL. Cobrem estado inicial,
tensão zero, aceleração, ciclo ativo, degrau de carga, reinício, parâmetros,
estabilidade, convergência e solução analítica. Erros transitórios RK4 históricos
com 1 / 0,5 / 0,25 ms: 7,42524e-6 / 4,27274e-7 / 2,56205e-8.
A DLL otimizada atual usa somente Windows/UCRT; o executável demonstrativo
utiliza bibliotecas GNU. Consulte [a compilação](../simulation/README.md).
