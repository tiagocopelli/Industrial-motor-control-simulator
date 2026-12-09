[CmdletBinding()]
param(
    [string]$Compilador = 'C:\msys64\ucrt64\bin\gfortran.exe',
    [switch]$ExecutarTestes
)

$ErrorActionPreference = 'Stop'
$raizSimulacao = [IO.Path]::GetFullPath($PSScriptRoot)
$raizProjeto = Split-Path -Parent $raizSimulacao
$pastaCompilacao = Join-Path $raizSimulacao 'build'
if (-not (Test-Path -LiteralPath $Compilador -PathType Leaf)) {
    $compiladorLocalizado = Get-Command gfortran.exe -ErrorAction SilentlyContinue
    if (-not $compiladorLocalizado) { throw 'GNU Fortran não encontrado. Informe o caminho completo em -Compilador.' }
    $Compilador = $compiladorLocalizado.Source
}
$Compilador = [IO.Path]::GetFullPath($Compilador)
$pastaCompilador = Split-Path -Parent $Compilador
$caminhoAnterior = $env:PATH
$env:PATH = $pastaCompilador + [IO.Path]::PathSeparator + $caminhoAnterior

function Invocar-Compilador([string[]]$ArgumentosCompilador) {
    & $Compilador @ArgumentosCompilador
    if ($LASTEXITCODE -ne 0) { throw "gfortran failed (exit $LASTEXITCODE)." }
}

try {
    New-Item -ItemType Directory -Force -Path $pastaCompilacao | Out-Null
    Push-Location -LiteralPath $pastaCompilacao
    try {
        & $Compilador --version
        $opcoesComuns = @('-std=f2018', '-Wall', '-Wextra', '-Wimplicit-interface',
                    '-Wconversion-extra', '-fimplicit-none', '-fno-fast-math', '-ffree-line-length-none')
        $fontes = @('solver_rk4', 'motor_model', 'motor_api')
        $modulosFinais = Join-Path $pastaCompilacao 'modules'
        $modulosTeste = Join-Path $pastaCompilacao 'test-modules'
        New-Item -ItemType Directory -Force -Path $modulosFinais, $modulosTeste | Out-Null
        $objetosFinais = @()
        $objetosTeste = @()
        foreach ($fonte in $fontes) {
            $arquivo = Join-Path $raizSimulacao "$fonte.f90"
            $objetoFinal = Join-Path $pastaCompilacao "$fonte.o"
            Invocar-Compilador ($opcoesComuns + @('-O2', '-g', '-J', $modulosFinais, '-I', $modulosFinais,
                                         '-c', $arquivo, '-o', $objetoFinal))
            $objetosFinais += $objetoFinal
            $objetoTeste = Join-Path $pastaCompilacao "$fonte.test.o"
            Invocar-Compilador ($opcoesComuns + @('-O0', '-g', '-fcheck=all', '-fbacktrace',
                                         '-J', $modulosTeste, '-I', $modulosTeste,
                                         '-c', $arquivo, '-o', $objetoTeste))
            $objetosTeste += $objetoTeste
        }

        # Exportar exatamente os oito símbolos públicos BIND(C), sem detalhes internos Fortran.
        $definicao = Join-Path $pastaCompilacao 'motor_simulator.def'
        @'
LIBRARY motor_simulator
EXPORTS
    motor_inicializar
    motor_reiniciar
    motor_avancar
    motor_ler_rpm
    motor_ler_corrente
    motor_ler_torque
    motor_definir_carga
    motor_ler_versao
'@ | Set-Content -LiteralPath $definicao -Encoding ASCII
        Invocar-Compilador (@('-shared', '-o', (Join-Path $pastaCompilacao 'motor_simulator.dll')) +
                          $objetosFinais + @($definicao, '-Wl,--exclude-all-symbols'))
        Invocar-Compilador ($opcoesComuns + @('-O2', '-g', '-I', $modulosFinais,
                                     (Join-Path $raizSimulacao 'main.f90')) +
                          $objetosFinais + @('-o', (Join-Path $pastaCompilacao 'motor_simulator.exe')))
        Invocar-Compilador ($opcoesComuns + @('-O0', '-g', '-fcheck=all', '-fbacktrace', '-I', $modulosTeste,
                                     (Join-Path $raizProjeto 'tests/test_motor_model.f90')) +
                          $objetosTeste + @('-o', (Join-Path $pastaCompilacao 'test_motor_model.exe')))

        $objdump = Join-Path $pastaCompilador 'objdump.exe'
        if (Test-Path -LiteralPath $objdump) {
            $inspecao = & $objdump -p (Join-Path $pastaCompilacao 'motor_simulator.dll')
            if ($LASTEXITCODE -ne 0) { throw 'Falha ao inspecionar a DLL.' }
            $inspecao | Set-Content -LiteralPath (Join-Path $pastaCompilacao 'dll-inspection.txt') -Encoding UTF8
            $simbolos = @($inspecao | ForEach-Object {
                # Aceitar a saída antiga de binutils e as novas colunas +base/hint.
                if ($_ -match '^\s*\[\s*\d+\]\s+(?:\+base\[\s*\d+\]\s+)?(?:[0-9a-fA-F]+\s+)?([A-Za-z_]\w*)\s*$') {
                    $Matches[1]
                }
            })
            $esperados = @('motor_inicializar', 'motor_reiniciar', 'motor_avancar', 'motor_ler_rpm',
                          'motor_ler_corrente', 'motor_ler_torque', 'motor_definir_carga', 'motor_ler_versao')
            if ($simbolos.Count -ne $esperados.Count -or
                @(Compare-Object ($esperados | Sort-Object) ($simbolos | Sort-Object)).Count -ne 0) {
                throw 'As exportações da DLL diferem da API documentada. Consulte dll-inspection.txt.'
            }
            Write-Host 'Os oito símbolos públicos da DLL foram verificados, sem decoração de nomes.'
            $inspecao | Select-String 'DLL Name:' | ForEach-Object { Write-Host $_.Line.Trim() }
            & $objdump -p (Join-Path $pastaCompilacao 'motor_simulator.exe') |
                Set-Content -LiteralPath (Join-Path $pastaCompilacao 'exe-inspection.txt') -Encoding UTF8
            if ($LASTEXITCODE -ne 0) { throw 'Falha ao inspecionar o executável.' }
        } else {
            throw 'objdump.exe é necessário na pasta do gfortran para verificar as exportações.'
        }
        if ($ExecutarTestes) {
            & (Join-Path $pastaCompilacao 'test_motor_model.exe')
            if ($LASTEXITCODE -ne 0) { throw 'Os testes unitários Fortran falharam.' }
        }
        Write-Host "Compilação concluída: $pastaCompilacao"
    } finally {
        Pop-Location
    }
} finally {
    $env:PATH = $caminhoAnterior
}
