'Referência CRC-16/MODBUS, verificações C e testes seriais/de desempenho no ESP32.'

import argparse
import math
import pathlib
import random
import subprocess
import sys
import time
import traceback


def criar_tabela():
    tabela = []
    for byte in range(256):
        valor = byte
        for _ in range(8):
            valor = (valor >> 1) ^ (0xA001 if valor & 1 else 0)
        tabela.append(valor)
    return tabela


TABELA = criar_tabela()


def referencia(dados):
    'Independent table-driven referência; firmware implementations são bitwise.'
    crc = 0xFFFF
    for byte in dados:
        crc = (crc >> 8) ^ TABELA[(crc ^ byte) & 255]
    return crc


def vetores_teste():
    yield b""
    yield b"123456789"
    yield b"\x00"
    yield b"\xff"
    for valor in range(256):
        yield bytes([valor])
    seed = 0x13579BDF
    dados = bytearray()
    for _ in range(1028):
        seed = (seed * 1664525 + 1013904223) & 0xFFFFFFFF
        dados.append(seed >> 24)
    for offset in range(4):
        for comprimento in (0, 1, 2, 3, 7, 8, 15, 16, 31, 32, 63, 64,
                       127, 128, 255, 256, 511, 512, 1024):
            yield bytes(dados[offset:offset + comprimento])


def resumo(implementations):
    valor = 2166136261
    for dados in vetores_teste():
        crc = referencia(dados)
        for _ in range(implementations):
            for byte in (crc & 255, crc >> 8):
                valor = ((valor ^ byte) * 16777619) & 0xFFFFFFFF
    return valor


def verificar_no_computador(executable):
    vectors = list(vetores_teste())
    rng = random.Random(0x13579BDF)
    for _ in range(300):
        vectors.append(bytes(rng.randrange(256) for _ in range(rng.randrange(2049))))
    conteudo = "".join(f"{i % 4}:{dados.hex().upper()}\n" for i, dados in enumerate(vectors))
    completed = subprocess.run([str(pathlib.Path(executable).resolve()), "--stream"],
                               input=conteudo, text=True, capture_output=True,
                               check=True, timeout=30)
    obtido = completed.stdout.splitlines()
    esperado = [f"{referencia(dados):04X}" for dados in vectors]
    assert obtido == esperado, 'computador C resultados differ de o independent Python referência'
    completed = subprocess.run([str(pathlib.Path(executable).resolve())],
                               text=True, capture_output=True, check=True, timeout=30)
    expected_line = (f"CRC16_TESTAR:APROVADO,VETORES=336,IMPLEMENTACOES=1,FALHAS=0,"
                     f"RESUMO={resumo(1):08X}")
    assert completed.stdout.strip() == expected_line, completed.stdout
    print(f"computador C vs Python: {len(vectors)} vectors aprovados (offsets 0..3).")
    print(completed.stdout.strip())


def verificar_serial(porta, prazo, depurar, skip_benchmark):
    import serial
    uart = serial.serial_for_url(porta, exclusive=True, do_not_open=True)
    uart.rts = False
    uart.dtr = False
    quantidade = 0
    benchmark_lines = []
    with uart:
        uart.baudrate = 115200
        uart.timeout = prazo
        uart.write_timeout = prazo
        time.sleep(2)
        uart.reset_input_buffer()

        def receber():
            bruto = uart.read_until(b"\n", size=1024)
            assert bruto.endswith(b"\n"), f"Incomplete resposta: {bruto!r}"
            linha = bruto[:-1].decode("ascii")
            if depurar:
                print("RX", linha, flush=True)
            return linha

        def enviar(texto, ending=b"\n"):
            if depurar:
                print("TX", repr(texto), flush=True)
            uart.write(texto.encode("ascii") + ending)

        def solicitar(texto, esperado, ending=b"\n"):
            nonlocal quantidade
            enviar(texto, ending)
            deadline = time.monotonic() + 30
            while True:
                linha = receber()
                # As linhas de desempenho podem aparecer entre respostas seriais normais.
                if linha.startswith("CRC16_DESEMPENHO:") and not texto.startswith("CRC16_DESEMPENHO"):
                    benchmark_lines.append(linha)
                    assert time.monotonic() < deadline, 'Command resposta prazo exceeded'
                    continue
                assert linha == esperado, f"{texto!r}: esperado {esperado!r}, recebido {linha!r}"
                quantidade += 1
                return

        solicitar("VERSAO", "VERSAO:0.5.0")
        solicitar("PARAR", "OK:PARAR")
        solicitar("DEFINIR_RPM:1500", "OK:1500")
        # Todos os caracteres ASCII imprimíveis de um byte e textos de comprimentos variados.
        rng = random.Random(0x13579BDF)
        texts = ["", "123456789", " ", "a:b:c", "INICIAR", "\\n"]
        texts += [chr(valor) for valor in range(32, 127)]
        texts += ["".join(chr(rng.randrange(32, 127)) for _ in range(rng.randrange(64 - len("CRC16_XTENSA:" ) + 1)))
                  for _ in range(50)]
        for i, texto in enumerate(texts):
            for nome in ("CRC16", "CRC16_C", "CRC16_XTENSA"):
                solicitar(f"{nome}:{texto}", f"{nome}:{referencia(texto.encode('ascii')):04X}",
                        b"\r\n" if i % 2 else b"\n")
        for nome in ("CRC16", "CRC16_C", "CRC16_XTENSA"):
            texto = "x" * (64 - len(nome) - 1)
            solicitar(f"{nome}:{texto}", f"{nome}:{referencia(texto.encode()):04X}")
            solicitar(f"{nome}:{texto}", f"{nome}:{referencia(texto.encode()):04X}", b"\r\n")
            solicitar(f"{nome}:{texto}x", "ERRO:COMANDO_MUITO_LONGO")
        for bruto in (b"CRC16:a\x00b\n", b"CRC16:\xff\n", b"CRC16:a\rb\n", b"CRC16:\t\n"):
            uart.write(bruto)
            assert receber() == "ERRO:COMANDO_DESCONHECIDO"
            quantidade += 1
        solicitar("CRC16", "ERRO:COMANDO_DESCONHECIDO")
        solicitar("CRC16_TESTAR:1", "ERRO:COMANDO_DESCONHECIDO")
        solicitar("CRC16_DESEMPENHO:1", "ERRO:COMANDO_DESCONHECIDO")
        solicitar("CRC16_TESTAR", "CRC16_TESTAR:INICIO")
        esperado = (f"CRC16_TESTAR:APROVADO,VETORES=336,IMPLEMENTACOES=2,FALHAS=0,"
                    f"RESUMO={resumo(2):08X}")
        obtido = receber()
        assert obtido == esperado, f"Internal C/ASM teste: esperado {esperado!r}, recebido {obtido!r}"
        quantidade += 1

        if not skip_benchmark:
            solicitar("MEDICAO:1000", "OK:MEDICAO:1000")
            solicitar("CRC16_DESEMPENHO", "CRC16_DESEMPENHO:INICIO,ITERACOES=1000,NUCLEO=0")
            solicitar("INICIAR", "ERRO:CRC16_OCUPADO")
            solicitar("CRC16_DESEMPENHO", "ERRO:CRC16_OCUPADO")
            solicitar("CRC16_TESTAR", "ERRO:CRC16_OCUPADO")
            # O trabalhador cede processamento, mantendo as tarefas serial e PID disponíveis.
            for _ in range(6):
                solicitar("TESTAR", "PRONTO")
                solicitar("PARAR", "OK:PARAR")
                solicitar("ESTADO", "ESTADO:PARADO,1500")
                solicitar("LER_SAIDA", "SAIDA:0.000")
                time.sleep(.05)
            deadline = time.monotonic() + 45
            while not any(linha.startswith("CRC16_DESEMPENHO:FIM") for linha in benchmark_lines):
                assert time.monotonic() < deadline, 'Benchmark prazo exceeded'
                # Uma leitura vazia pode ocorrer entre os lotes de resultados; conservar o
                # prazo normal do comando e permitir a duração total da medição de desempenho.
                bruto = uart.read_until(b"\n", size=1024)
                if not bruto:
                    continue
                assert bruto.endswith(b"\n"), bruto
                linha = bruto[:-1].decode("ascii")
                assert linha.startswith("CRC16_DESEMPENHO:"), linha
                benchmark_lines.append(linha)
            validar_desempenho(benchmark_lines)
            # Sem medições durante o ensaio: uma medição expirada não pode iniciar o PID.
            solicitar("INICIAR", "ERRO:MEDICAO_EXPIRADA")
            print('medido on-device resultados (nenhum assumed speedup):')
            for linha in benchmark_lines:
                print(linha)

        # Rejeitar medição de desempenho com o controle ativo e preservar a proteção temporal.
        solicitar("DEFINIR_PID:0.1,0,0", "OK:DEFINIR_PID")
        solicitar("MEDICAO:1000", "OK:MEDICAO:1000")
        solicitar("INICIAR", "OK:INICIAR")
        solicitar("CRC16_DESEMPENHO", "ERRO:CONTROLADOR_EM_EXECUCAO")
        solicitar("MEDICAO:1000", "OK:MEDICAO:1000")
        solicitar("CRC16_TESTAR", "ERRO:CONTROLADOR_EM_EXECUCAO")
        solicitar("MEDICAO:1000", "OK:MEDICAO:1000")
        solicitar("CRC16:123456789", "CRC16:4B37")
        time.sleep(.65)
        solicitar("ESTADO", "ESTADO:PARADO,1500")
        solicitar("LER_SAIDA", "SAIDA:0.000")
        solicitar("INICIAR", "ERRO:MEDICAO_EXPIRADA")
        solicitar("MEDICAO:1000", "OK:MEDICAO:1000")
        solicitar("INICIAR", "OK:INICIAR")
        solicitar("PARAR", "OK:PARAR")
        solicitar("LER_SAIDA", "SAIDA:0.000")
        solicitar("DEFINIR_PID:0.08,0.12,0.005", "OK:DEFINIR_PID")
        solicitar("DEFINIR_RPM:0", "OK:0")
        solicitar("MEDICAO:0", "OK:MEDICAO:0")
        solicitar("REINICIAR_PID", "OK:REINICIAR_PID")
    print(f"todos {quantidade} CRC serial resposta verificações aprovados.")


def validar_desempenho(lines):
    linhas = [linha for linha in lines if linha.startswith("CRC16_DESEMPENHO:TAMANHO=")]
    assert len(linhas) == 4, lines
    for linha, size in zip(linhas, (16, 64, 256, 1024)):
        fields = dict(item.split("=", 1) for item in linha.split(":", 1)[1].split(","))
        assert int(fields.pop("TAMANHO")) == size
        valores = {key: float(valor) for key, valor in fields.items()}
        assert set(valores) == {"MEDIA_C", "MEDIANA_C", "MEDIA_XTENSA", "MEDIANA_XTENSA", "CICLOS_BYTE_C",
                               "CICLOS_BYTE_XTENSA", "MEDIANA_CICLOS_BYTE_C", "MEDIANA_CICLOS_BYTE_XTENSA", "RAZAO", "RAZAO_MEDIANAS"}
        assert all(math.isfinite(valor) and valor > 0 for valor in valores.values()), linha
        for implementacao in ("C", "XTENSA"):
            assert abs(valores[f"CICLOS_BYTE_{implementacao}"] - valores[f"MEDIA_{implementacao}"] / size) < .001
            assert abs(valores[f"MEDIANA_CICLOS_BYTE_{implementacao}"] - valores[f"MEDIANA_{implementacao}"] / size) < .001
        assert math.isclose(valores["RAZAO"], valores["MEDIA_C"] / valores["MEDIA_XTENSA"], rel_tol=.002, abs_tol=.001)
        assert math.isclose(valores["RAZAO_MEDIANAS"], valores["MEDIANA_C"] / valores["MEDIANA_XTENSA"], rel_tol=.002, abs_tol=.001)
    assert lines[-1] == "CRC16_DESEMPENHO:FIM,NUCLEO=0,ITERACOES=1000", lines


def principal():
    analisador = argparse.ArgumentParser(description=__doc__)
    analisador.add_argument("porta", nargs="?", help="Serial port, e.g. COM11")
    analisador.add_argument("--executavel-c", help='comparar compiled computador teste C code para Python')
    analisador.add_argument("--sem-desempenho", action="store_true")
    analisador.add_argument("--depurar", action="store_true")
    analisador.add_argument("--prazo", type=float, default=2)
    argumentos = analisador.parse_args()
    if not argumentos.porta and not argumentos.executavel_c:
        analisador.error('Provide um serial port e/ou --executavel-c')
    if not math.isfinite(argumentos.prazo) or argumentos.prazo <= 0:
        analisador.error('--prazo deve ser finito e positivo')
    try:
        assert referencia(b"123456789") == 0x4B37
        if argumentos.executavel_c:
            verificar_no_computador(argumentos.executavel_c)
        if argumentos.porta:
            verificar_serial(argumentos.porta, argumentos.prazo, argumentos.depurar, argumentos.sem_desempenho)
    except Exception as erro:
        if argumentos.depurar:
            traceback.print_exc()
        print(f"FALHOU: {type(erro).__name__}: {erro}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(principal())
