[CmdletBinding()]
param(
    [string]$Compilador = 'G:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe',
    [string]$DllMotor = '',
    [string]$DiretorioBibliotecas = 'C:\msys64\ucrt64\bin',
    [string]$Objdump = 'C:\msys64\ucrt64\bin\objdump.exe',
    [string]$CompiladorLazarus = 'G:\lazarus\lazbuild.exe',
    [switch]$SemInterface,
    [switch]$ExecutarTestes
)
$ErrorActionPreference = 'Stop'
$raizSupervisor = [IO.Path]::GetFullPath($PSScriptRoot)
$raizProjeto = Split-Path -Parent $raizSupervisor
$pastaCompilacao = Join-Path $raizSupervisor 'build'
if (-not $DllMotor) { $DllMotor = Join-Path $raizProjeto 'simulation/build/motor_simulator.dll' }
foreach ($obrigatorio in @($Compilador, $DllMotor, $Objdump)) {
    if (-not (Test-Path -LiteralPath $obrigatorio -PathType Leaf)) { throw "Arquivo obrigatório ausente: $obrigatorio" }
}
$Compilador = [IO.Path]::GetFullPath($Compilador)
$DllMotor = [IO.Path]::GetFullPath($DllMotor)
$DiretorioBibliotecas = [IO.Path]::GetFullPath($DiretorioBibliotecas)
$cpu = (& $Compilador -iTP | Out-String).Trim()
if ($LASTEXITCODE -ne 0) { throw 'Não foi possível consultar a CPU de destino do FPC.' }
$sistema = (& $Compilador -iTO | Out-String).Trim()
if ($LASTEXITCODE -ne 0) { throw 'Não foi possível consultar o sistema de destino do FPC.' }
if ($cpu -ne 'x86_64' -or $sistema -ne 'win64') { throw "Expected x86_64/win64 FPC, got $cpu/$sistema." }
Write-Host "Destino FPC: $cpu/$sistema"
& $Compilador -iV
if ($LASTEXITCODE -ne 0) { throw 'Falha ao consultar a versão do FPC.' }

function Confirmar-Win64([string]$NomeArquivo) {
    $informacoes = & $Objdump -f $NomeArquivo
    if ($LASTEXITCODE -ne 0 -or -not ($informacoes -match 'file format pei-x86-64')) {
        throw "Não é uma imagem PE Win64: $NomeArquivo"
    }
}

# Inspecionar recursivamente as importações reais. Não copiar DLLs GNU desnecessárias.
$bibliotecas = @{}
$inspecionados = @{}
function Localizar-Bibliotecas([string]$NomeArquivo) {
    if ($inspecionados.ContainsKey($NomeArquivo)) { return }
    $inspecionados[$NomeArquivo] = $true
    Confirmar-Win64 $NomeArquivo
    $informacoes = & $Objdump -p $NomeArquivo
    if ($LASTEXITCODE -ne 0) { throw "Falha ao inspecionar importações: $NomeArquivo" }
    foreach ($linha in $informacoes) {
        if ($linha -match 'DLL Name:\s*(\S+)') {
            $nome = $Matches[1]
            if ($nome -match '^(api-ms-win-|ext-ms-win-)' -or
                $nome -match '^(KERNEL32|KERNELBASE|ADVAPI32|NTDLL|MSVCRT|UCRTBASE|USER32|OLE32|SHELL32|WS2_32)\.dll$') {
                continue
            }
            $vizinho = Join-Path (Split-Path -Parent $NomeArquivo) $nome
            $biblioteca = Join-Path $DiretorioBibliotecas $nome
            if (Test-Path -LiteralPath $vizinho -PathType Leaf) { $resolvido = $vizinho }
            elseif (Test-Path -LiteralPath $biblioteca -PathType Leaf) { $resolvido = $biblioteca }
            else { throw "Missing non-system dependency $nome required by $NomeArquivo" }
            if ($bibliotecas.ContainsKey($nome) -and $bibliotecas[$nome] -ne $resolvido) {
                throw "Conflicting dependency sources for $nome"
            }
            $bibliotecas[$nome] = $resolvido
            Localizar-Bibliotecas $resolvido
        }
    }
}

New-Item -ItemType Directory -Force -Path $pastaCompilacao | Out-Null
Localizar-Bibliotecas $DllMotor
Copy-Item -LiteralPath $DllMotor -Destination (Join-Path $pastaCompilacao 'motor_simulator.dll') -Force
$manifesto = @('motor_simulator.dll <- ' + $DllMotor)
foreach ($nome in ($bibliotecas.Keys | Sort-Object)) {
    Copy-Item -LiteralPath $bibliotecas[$nome] -Destination (Join-Path $pastaCompilacao $nome) -Force
    $manifesto += "$nome <- $($bibliotecas[$nome])"
}
$manifesto | Set-Content -LiteralPath (Join-Path $pastaCompilacao 'runtime-manifest.txt') -Encoding UTF8
Write-Host "DLL do motor copiada com $($bibliotecas.Count) dependências de execução adicionais."
& $Objdump -p $DllMotor | Set-Content -LiteralPath (Join-Path $pastaCompilacao 'motor-dll-inspection.txt') -Encoding UTF8
if ($LASTEXITCODE -ne 0) { throw 'Falha ao inspecionar as exportações.' }

Push-Location -LiteralPath $pastaCompilacao
try {
    foreach ($alvo in @('demo', 'tests', 'serial-tests', 'hil-demo', 'hil-tests', 'serial-benchmark', 'clock-benchmark', 'worker-tests', 'spreadsheet-tests')) {
        $pastaUnidades = Join-Path $pastaCompilacao "units/$alvo"
        New-Item -ItemType Directory -Force -Path $pastaUnidades | Out-Null
        $opcoes = @('-Mobjfpc', '-Sh', '-Twin64', '-Px86_64', '-gl', '-vewnh',
                   "-Fu$raizSupervisor", "-FU$pastaUnidades", "-FE$pastaCompilacao")
        if ($alvo -eq 'clock-benchmark') {
            $fonte = Join-Path $raizProjeto 'tests/benchmark_hil_clock.lpr'
            $saida = Join-Path $pastaCompilacao 'benchmark_hil_clock.exe'
            $opcoes += '-O2'
        } elseif ($alvo -eq 'demo' -or $alvo -eq 'hil-demo' -or $alvo -eq 'serial-benchmark') {
            if ($alvo -eq 'serial-benchmark') { $nomeBase = 'serial_benchmark' }
            elseif ($alvo -eq 'hil-demo') { $nomeBase = 'hil_demo' } else { $nomeBase = 'motor_demo' }
            $fonte = Join-Path $raizSupervisor "$nomeBase.lpr"
            $saida = Join-Path $pastaCompilacao "$nomeBase.exe"
            $opcoes += '-O2'
        } else {
            if ($alvo -eq 'spreadsheet-tests') {
                $fonte = Join-Path $raizProjeto 'tests/test_spreadsheet_export.lpr'
                $saida = Join-Path $pastaCompilacao 'test_spreadsheet_export.exe'
            } elseif ($alvo -eq 'worker-tests') {
                $fonte = Join-Path $raizProjeto 'tests/test_hil_worker.lpr'
                $saida = Join-Path $pastaCompilacao 'test_hil_worker.exe'
            } elseif ($alvo -eq 'hil-tests') {
                $fonte = Join-Path $raizProjeto 'tests/test_hil_controller.lpr'
                $saida = Join-Path $pastaCompilacao 'test_hil_controller.exe'
            } elseif ($alvo -eq 'serial-tests') {
                $fonte = Join-Path $raizProjeto 'tests/test_serial_comm.lpr'
                $saida = Join-Path $pastaCompilacao 'test_serial_comm.exe'
            } else {
                $fonte = Join-Path $raizProjeto 'tests/test_motor_pascal.lpr'
                $saida = Join-Path $pastaCompilacao 'test_motor_pascal.exe'
            }
            $opcoes += @('-O1', '-Cr', '-Co', '-Sa')
        }
        & $Compilador @opcoes "-o$saida" $fonte
        if ($LASTEXITCODE -ne 0) { throw "Pascal $alvo compilation failed ($LASTEXITCODE)." }
        Confirmar-Win64 $saida
    }
    if ($ExecutarTestes) {
        & (Join-Path $pastaCompilacao 'test_motor_pascal.exe')
        if ($LASTEXITCODE -ne 0) { throw 'Os testes de integração Pascal falharam.' }
        & (Join-Path $pastaCompilacao 'test_serial_comm.exe')
        if ($LASTEXITCODE -ne 0) { throw 'Os testes seriais determinísticos falharam.' }
        & (Join-Path $pastaCompilacao 'test_hil_controller.exe')
        if ($LASTEXITCODE -ne 0) { throw 'Os testes HIL determinísticos falharam.' }
        & (Join-Path $pastaCompilacao 'test_hil_worker.exe')
        if ($LASTEXITCODE -ne 0) { throw 'Os testes determinísticos da interface e do trabalhador falharam.' }
    }
    if (-not $SemInterface) {
        if (-not (Test-Path -LiteralPath $CompiladorLazarus -PathType Leaf)) {
            throw 'Lazbuild não encontrado. Informe -CompiladorLazarus ou use -SemInterface para compilar apenas o console.'
        }
        $pastaLazarus = Split-Path -Parent ([IO.Path]::GetFullPath($CompiladorLazarus))
        $perfil = Join-Path $pastaCompilacao 'lazarus-profile'
        New-Item -ItemType Directory -Force -Path $perfil | Out-Null
        # Manter a configuração Lazarus local e utilizar as unidades LCL/TAChart já compiladas.
        & $CompiladorLazarus "--primary-config-path=$perfil" "--lazarusdir=$pastaLazarus" "--compiler=$Compilador" `
            --widgetset=win32 --cpu=x86_64 --os=win64 --skip-dependencies `
            (Join-Path $raizSupervisor 'motor_supervisor.lpi')
        if ($LASTEXITCODE -ne 0) { throw 'Falha na compilação do supervisório Lazarus.' }
        Confirmar-Win64 (Join-Path $pastaCompilacao 'motor_supervisor.exe')
        & $CompiladorLazarus "--primary-config-path=$perfil" "--lazarusdir=$pastaLazarus" "--compiler=$Compilador" `
            --widgetset=win32 --cpu=x86_64 --os=win64 --skip-dependencies `
            (Join-Path $raizProjeto 'tests/test_supervisory_gui.lpi')
        if ($LASTEXITCODE -ne 0) { throw 'Falha na compilação do teste da interface nativa.' }
        Confirmar-Win64 (Join-Path $pastaCompilacao 'test_supervisory_gui.exe')
        if ($ExecutarTestes) {
            & (Join-Path $pastaCompilacao 'test_supervisory_gui.exe')
            if ($LASTEXITCODE -ne 0) { throw 'Os testes dos gráficos nativos falharam.' }
        }
    }
    Write-Host "Compilação concluída: $pastaCompilacao"
} finally { Pop-Location }
