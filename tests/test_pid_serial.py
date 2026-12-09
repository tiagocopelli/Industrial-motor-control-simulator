'Hardware integration testes para PID firmware v0.5.0 (requires pyserial).'

import argparse
import math
import sys
import time
import traceback

import serial


def executar(porta, prazo, depurar=False):
    uart = serial.serial_for_url(porta, exclusive=True, do_not_open=True)
    uart.rts = False
    uart.dtr = False
    verificacoes = 0
    rpm_renovacao = None
    ultimo_envio_medicao = 0.0
    with uart:
        uart.baudrate = 115200
        uart.timeout = prazo
        uart.write_timeout = prazo
        time.sleep(2)
        uart.reset_input_buffer()

        def receber():
            bruto = uart.read_until(b"\n", size=256)
            assert bruto.endswith(b"\n"), f"ausente resposta/LF: {bruto!r}"
            return bruto[:-1].decode("ascii")

        def trocar_mensagem(texto, esperado=None):
            nonlocal verificacoes, ultimo_envio_medicao
            enviado = time.monotonic()
            uart.write(texto.encode("ascii") + b"\n")
            resposta = receber()
            if texto.startswith("MEDICAO:") and resposta.startswith("OK:MEDICAO:"):
                ultimo_envio_medicao = enviado
            if depurar:
                print(f"{texto!r} -> {resposta!r} ({time.monotonic() - enviado:.3f}s)", flush=True)
            if esperado is not None:
                assert resposta == esperado, f"{texto}: esperado {esperado!r}, recebido {resposta!r}"
            verificacoes += 1
            return resposta

        def comando(texto, esperado=None):
            # Manter medições recentes nos testes em execução. Usar o mesmo
            # proprietário serial, sem tarefa de escrita paralela que misture respostas.
            if (rpm_renovacao is not None and not texto.startswith("MEDICAO:")
                    and time.monotonic() - ultimo_envio_medicao >= .1):
                trocar_mensagem(f"MEDICAO:{rpm_renovacao}", f"OK:MEDICAO:{rpm_renovacao}")
            return trocar_mensagem(texto, esperado)

        def ganhos(esperado):
            resposta = comando("LER_PID")
            assert resposta.startswith("PID:"), resposta
            valores = [float(x) for x in resposta[4:].split(",")]
            assert len(valores) == 3
            for obtido, desejado in zip(valores, esperado):
                assert math.isclose(obtido, desejado, rel_tol=1e-6, abs_tol=1e-9), resposta

        def telemetria():
            resposta = comando("TELEMETRIA")
            assert resposta.startswith("TELEMETRIA:"), resposta
            fields = resposta[len("TELEMETRIA:"):].split(",")
            assert len(fields) == 4, resposta
            state, sp, fb, saida = fields[0], int(fields[1]), int(fields[2]), float(fields[3])
            assert state in ("PARADO", "EM_EXECUCAO")
            assert 0 <= sp <= 3000 and 0 <= fb <= 3000
            assert math.isfinite(saida) and 0 <= saida <= 100
            if state == "PARADO":
                assert saida == 0, resposta
            return state, sp, fb, saida

        def conferir_telemetria(esperado):
            obtido = telemetria()
            assert obtido == esperado, f"TELEMETRIA: esperado {esperado!r}, recebido {obtido!r}"

        def saida(esperado=None):
            resposta = comando("LER_SAIDA")
            assert resposta.startswith("SAIDA:"), resposta
            valor = float(resposta[len("SAIDA:"):])
            assert math.isfinite(valor) and 0 <= valor <= 100, resposta
            if esperado is not None:
                assert abs(valor - esperado) <= .01, (valor, esperado)
            return valor

        comando("VERSAO", "VERSAO:0.5.0")
        comando("PARAR", "OK:PARAR")
        comando("DEFINIR_PID:0.08,0.12,0.005", "OK:DEFINIR_PID")
        ganhos((.08, .12, .005))
        comando("DEFINIR_RPM:1500", "OK:1500")
        comando("MEDICAO:1000", "OK:MEDICAO:1000")
        conferir_telemetria(("PARADO", 1500, 1000, 0))

        # Comandos inválidos não devem alterar o controlador parado.
        antes = telemetria()
        for texto in ("", "-1,0,0", "nan,0,0", "NaN,0,0", "inf,0,0", "0,1e999,0",
                     "0,0,1e-999", "0,0,-0.1", "1,2", "1,2,3,4", ",1,2",
                     "1,,2", "1,2,", " 1,2,3", "1,2,3 ", "+1,2,3", "0x1,2,3",
                     "1.,2,3", ".1,2,3"):
            comando("DEFINIR_PID:" + texto, "ERRO:PID_INVALIDO")
            ganhos((.08, .12, .005))
            conferir_telemetria(antes)
        for texto in ("", "-1", "+1", "3001", "nan", "inf", "1.5", " 1", "1 "):
            comando("MEDICAO:" + texto, "ERRO:MEDICAO_INVALIDA")
            conferir_telemetria(antes)
        for texto in ("LER_PID:1", "LER_SAIDA:1", "REINICIAR_PID:1", "TELEMETRIA:1"):
            comando(texto, "ERRO:COMANDO_DESCONHECIDO")
        comando("DEFINIR_PID:1e-1,0,0", "OK:DEFINIR_PID")
        ganhos((.1, 0, 0))

        # A saída puramente proporcional é determinística mesmo com variação da tarefa.
        rpm_renovacao = 1000
        comando("MEDICAO:1000", "OK:MEDICAO:1000")
        comando("INICIAR", "OK:INICIAR")
        time.sleep(.06)
        saida(50)
        comando("INICIAR", "OK:INICIAR")
        saida(50)
        conferir_telemetria(("EM_EXECUCAO", 1500, 1000, 50))
        comando("PARAR", "OK:PARAR")
        saida(0)
        comando("ESTADO", "ESTADO:PARADO,1500")
        comando("MEDICAO:1000", "OK:MEDICAO:1000")
        comando("INICIAR", "OK:INICIAR")
        time.sleep(.06)
        saida(50)
        comando("REINICIAR_PID", "OK:REINICIAR_PID")
        saida(0)
        conferir_telemetria(("PARADO", 1500, 1000, 0))

        # Forçar expiração enviando medições inválidas; elas não devem renovar o relógio.
        rpm_renovacao = None
        comando("MEDICAO:1000", "OK:MEDICAO:1000")
        comando("INICIAR", "OK:INICIAR")
        deadline = time.monotonic() + .65
        while time.monotonic() < deadline:
            comando("MEDICAO:nan", "ERRO:MEDICAO_INVALIDA")
            time.sleep(.05)
        comando("ESTADO", "ESTADO:PARADO,1500")
        saida(0)
        comando("INICIAR", "ERRO:MEDICAO_EXPIRADA")
        comando("MEDICAO:1000", "OK:MEDICAO:1000")
        conferir_telemetria(("PARADO", 1500, 1000, 0))
        rpm_renovacao = 1000
        comando("INICIAR", "OK:INICIAR")
        time.sleep(.06)
        saida(50)

        # Exercitar instantâneos e escritas durante várias atualizações periódicas do PID.
        # Um único cliente possui a porta; a tarefa PID é a parte concorrente.
        for i in range(60):
            sp, fb = ((1500, 1000) if i % 2 else (2500, 2000))
            rpm_renovacao = fb
            comando(f"MEDICAO:{fb}", f"OK:MEDICAO:{fb}")
            comando(f"DEFINIR_RPM:{sp}", f"OK:{sp}")
            comando("INICIAR", "OK:INICIAR")
            state, seen_sp, seen_fb, _ = telemetria()
            assert (state, seen_sp, seen_fb) == ("EM_EXECUCAO", sp, fb), (
                'Inconsistent EM_EXECUCAO instantâneo', state, seen_sp, seen_fb, sp, fb)
            comando("ESTADO", f"ESTADO:EM_EXECUCAO,{sp}")
            saida()
            time.sleep(.025)
            saida(50)
            comando("PARAR", "OK:PARAR")
            conferir_telemetria(("PARADO", sp, fb, 0))

        # Verificar erro zero e saturação na tarefa de controle real.
        for sp, fb, esperado in ((1000, 1000, 0), (3000, 0, 100), (0, 3000, 0)):
            rpm_renovacao = fb
            comando(f"DEFINIR_RPM:{sp}", f"OK:{sp}")
            comando(f"MEDICAO:{fb}", f"OK:MEDICAO:{fb}")
            comando("INICIAR", "OK:INICIAR")
            time.sleep(.06)
            saida(esperado)
            comando("PARAR", "OK:PARAR")
            saida(0)
        rpm_renovacao = None
        comando("DEFINIR_PID:0.08,0.12,0.005", "OK:DEFINIR_PID")
        comando("DEFINIR_RPM:0", "OK:0")
        comando("MEDICAO:0", "OK:MEDICAO:0")
        comando("REINICIAR_PID", "OK:REINICIAR_PID")
        comando("ESTADO", "ESTADO:PARADO,0")
    print(f"todos {verificacoes} PID serial resposta verificações aprovados.")


def principal():
    analisador = argparse.ArgumentParser(description=__doc__)
    analisador.add_argument("porta", help="Serial port, e.g. COM11")
    analisador.add_argument("--prazo", type=float, default=2)
    analisador.add_argument("--depurar", action="store_true")
    argumentos = analisador.parse_args()
    if not math.isfinite(argumentos.prazo) or argumentos.prazo <= 0:
        analisador.error('--prazo deve ser finito e positivo')
    try:
        executar(argumentos.porta, argumentos.prazo, argumentos.depurar)
    except (serial.SerialException, AssertionError, OSError, ValueError) as erro:
        if argumentos.depurar:
            traceback.print_exc()
        print(f"FALHOU: {erro}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(principal())
