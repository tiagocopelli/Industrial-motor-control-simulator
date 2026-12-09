# Integração Pascal–Fortran

motor_api.pas oferece TBibliotecaMotor para a DLL 0.2.0. As oito exportações
em português e os retornos estão em [motor-simulation.md](motor-simulation.md).
TParametrosMotor possui oito doubles, nesta ordem: TensaoNominal, Resistencia,
Indutancia, Inercia, AtritoViscoso, ConstanteTorque, ConstanteFCEM e TorqueCarga.
O registro tem 64 bytes, com empacotamento C. O código verifica os tamanhos
de ponteiro, Double, LongInt e SizeUInt na compilação.

## Ciclo de vida

~~~pascal
Motor := TBibliotecaMotor.Create;
try
  Motor.Carregar;
  if Motor.Inicializar() <> MOTOR_OK then
    raise Exception.Create('Falha ao inicializar.');
  if Motor.Avancar(50, 0.020) <> MOTOR_OK then
    raise Exception.Create('Falha de integração.');
finally
  Motor.Free;
end;
~~~

Métodos: Carregar, Descarregar, Inicializar, Reiniciar, Avancar, DefinirCarga,
LerRPM, LerCorrente, LerTorque e Versao. Chamadas antes de carregar/inicializar
são rejeitadas. GetProcAddress resolve todos os símbolos obrigatórios antes
de disponibilizar a biblioteca. A destruição descarrega e limpa os ponteiros.

Caminhos relativos resolvem ao lado do executável. Caminhos absolutos completos
são aceitos; caminhos ambíguos de unidade são rejeitados. LoadLibraryExW
restringe dependências à pasta confiável e System32, sem pesquisa insegura no
diretório atual/PATH. O script copia apenas importações não pertencentes ao sistema.

Fortran valida IEEE e devolve erros. O invólucro preserva/restaura a máscara
de exceções de ponto flutuante em cada chamada, evitando interrupção anterior
à validação. Diferentes objetos compartilham a instância da mesma DLL;
não criam motores independentes nem sincronização automática. Na GUI, somente
o trabalhador acessa a DLL; eventos LCL não executam chamadas Fortran.

~~~powershell
powershell -NoProfile -ExecutionPolicy Bypass -File simulation/build.ps1 -ExecutarTestes
powershell -NoProfile -ExecutionPolicy Bypass -File supervisory/build.ps1 -ExecutarTestes
.\supervisory\build\motor_demo.exe --ciclo-ativo 50 --carga 0 --saida demonstracao_nova.csv
~~~

A demonstração de 10 s gera 501 linhas. Historicamente, com ciclo ativo de 50%,
foram obtidos 1572,825320 RPM, 0,235294 A e 0,016471 N.m. São dados simulados,
não medições físicas. Os 2338 testes Pascal/Fortran verificam ABI, evolução,
leituras, entradas inválidas, carregamento, símbolos, dependências,
descarregamento e reinicialização. A API Python acrescenta 14 testes.
