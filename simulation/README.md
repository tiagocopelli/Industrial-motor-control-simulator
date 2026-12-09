# Simulador matemático do motor DC

Modelo Fortran em precisão dupla, com RK4 e API C de 64 bits. Versão atual
da DLL: **0.2.0**, com símbolos exportados em português.

## Compilar e executar

~~~powershell
powershell -NoProfile -ExecutionPolicy Bypass -File simulation/build.ps1 -ExecutarTestes
$env:PATH = 'C:\msys64\ucrt64\bin;' + $env:PATH
.\simulation\build\motor_simulator.exe --ciclo-ativo 50 --carga 0 --duracao 10 --saida simulation/build/motor_novo.csv
python tests/test_motor_api.py
~~~

O compilador padrão é C:\msys64\ucrt64\bin\gfortran.exe, substituível por
-Compilador. O script habilita avisos, verificações de execução nos testes,
inspeção das oito exportações e opções que preservam a validação IEEE.
O PATH é alterado apenas no processo e restaurado ao terminar.

Artefatos em simulation/build/: motor_simulator.exe, motor_simulator.dll e
test_motor_model.exe. A demonstração avança tempo simulado, sem espera real.
Padrões: 50% de ciclo ativo, carga zero e 10 s. A duração deve ser maior que zero
e no máximo 3600 s. Escolha nomes novos: a demonstração de console substitui
saídas existentes, diferentemente da GUI, que as rejeita.

CSV atual, com ponto decimal e separação por vírgulas:

~~~text
tempo_s,ciclo_ativo_pct,velocidade_rpm,corrente_a,torque_nm,torque_carga_nm
~~~

## Organização e limites

- motor_model.f90: módulo modelo_motor, parâmetros hipotéticos e equações.
- solver_rk4.f90: módulo integrador_rk4 independente do hardware.
- motor_api.f90: módulo api_motor, BIND(C) e uma única instância do motor.
- main.f90: demonstração e gravação CSV.

Os parâmetros são hipotéticos: 24 V, 2 ohms, 0,01 H, inércia 0,001 kg.m²,
atrito viscoso 0,0001 N.m.s/rad, Kt=0,07 N.m/A, Ke=0,07 V.s/rad e carga zero.
O período externo nominal é 20 ms; o passo interno máximo é 1 ms, reduzido
pela proteção numérica quando necessário. Não há saturação artificial dos
estados. Uma carga externa pode inverter a rotação, inclusive com ciclo ativo zero.
NaN, infinito, parâmetros inválidos e integração instável são rejeitados.

A suíte Fortran tem 5378 verificações e a API Python 14 testes. Cobrem estado
inicial, tensão zero, aceleração, ciclos ativos, carga, reinício, entradas
inválidas, estabilidade, convergência RK4 e regime analítico. A DLL otimizada
atual importa somente componentes Windows/UCRT; o executável utiliza bibliotecas
GNU. Não copie dependências sem verificar as importações reais.
Consulte [equações e API](../docs/motor-simulation.md).
