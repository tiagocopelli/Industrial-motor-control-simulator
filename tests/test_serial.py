"""Testar o firmware v0.5.0 em um ESP32 recém-reiniciado pela USB-UART."""

import argparse
import sys
import time
import traceback

import serial


HELP = ("COMANDOS:TESTAR,VERSAO,INICIAR,PARAR,DEFINIR_RPM:<0-3000>,ESTADO,AJUDA,"
        "DEFINIR_PID:<Kp>,<Ki>,<Kd>,LER_PID,MEDICAO:<0-3000>,LER_SAIDA,REINICIAR_PID,TELEMETRIA,"
        "CRC16:<text>,CRC16_C:<text>,CRC16_XTENSA:<text>,CRC16_TESTAR,CRC16_DESEMPENHO")


def executar(porta, prazo):
    verificacoes = 0
    # Reproduzir a abertura do esptool: padrão pyserial (9600, 8N1,
    # sem controle de fluxo), linhas de reinício inativas e mudança para 115200.
    uart = serial.serial_for_url(porta, exclusive=True, do_not_open=True)
    uart.rts = False
    uart.dtr = False
    with uart:
        uart.baudrate = 115200
        uart.timeout = prazo
        uart.write_timeout = prazo
        # Algumas pontes reiniciam ao abrir. Ignorar a saída ROM antes dos testes.
        time.sleep(2)
        uart.reset_input_buffer()

        def conferir(esperado):
            nonlocal verificacoes
            bruto = uart.read_until(b"\n", size=1024)
            desejado = esperado.encode("ascii") + b"\n"
            if bruto != desejado:
                raise AssertionError(f"esperado {desejado!r}, recebido {bruto!r}")
            verificacoes += 1

        def trocar_mensagem(comando, esperado, ending=b"\n"):
            uart.write(comando.encode("ascii") + ending)
            conferir(esperado)
            print(f"APROVADO {comando!r} -> {esperado}")

        trocar_mensagem("ESTADO", "ESTADO:PARADO,0")
        for ending in (b"\n", b"\r\n"):
            trocar_mensagem("TESTAR", "PRONTO", ending)
            trocar_mensagem("VERSAO", "VERSAO:0.5.0", ending)
            trocar_mensagem("AJUDA", HELP, ending)
            trocar_mensagem("MEDICAO:1000", "OK:MEDICAO:1000", ending)
            trocar_mensagem("INICIAR", "OK:INICIAR", ending)
            trocar_mensagem("INICIAR", "OK:INICIAR", ending)
            trocar_mensagem("DEFINIR_RPM:1500", "OK:1500", ending)
            trocar_mensagem("MEDICAO:1000", "OK:MEDICAO:1000", ending)
            trocar_mensagem("ESTADO", "ESTADO:EM_EXECUCAO,1500", ending)
            trocar_mensagem("PARAR", "OK:PARAR", ending)
            trocar_mensagem("PARAR", "OK:PARAR", ending)
            trocar_mensagem("ESTADO", "ESTADO:PARADO,1500", ending)
            for valor in ("0", "3000", "0001500"):
                trocar_mensagem(f"DEFINIR_RPM:{valor}", f"OK:{int(valor)}", ending)
            for valor in ("", "-1", "+1", "3001", "99999999999999999999",
                          "1.5", "1e3", "abc", " 1500", "1500 ", "15 00"):
                trocar_mensagem(f"DEFINIR_RPM:{valor}", "ERRO:RPM_INVALIDO", ending)
                trocar_mensagem("ESTADO", "ESTADO:PARADO,1500", ending)
            for comando in ("", "DESCONHECIDO", "testar", "TESTAR ", " TESTAR",
                            "DEFINIR_RPM", "INICIAR:1", "TESTAR\rX"):
                trocar_mensagem(comando, "ERRO:COMANDO_DESCONHECIDO", ending)
            trocar_mensagem("X" * 64, "ERRO:COMANDO_DESCONHECIDO", ending)
            trocar_mensagem("X" * 65, "ERRO:COMANDO_MUITO_LONGO", ending)
            trocar_mensagem("X" * 200 + "INICIAR", "ERRO:COMANDO_MUITO_LONGO", ending)
            trocar_mensagem("ESTADO", "ESTADO:PARADO,1500", ending)
            trocar_mensagem("TESTAR", "PRONTO", ending)

        # Rejeitar NUL interno, outros controles e bytes fora de ASCII.
        for conteudo in (b"TESTAR\x00\n", b"TESTAR\t\n", b"\xff\n"):
            uart.write(conteudo)
            conferir("ERRO:COMANDO_DESCONHECIDO")

        # Comandos podem ser fragmentados entre leituras ou agrupados em uma escrita.
        uart.write(b"DEFINIR_RPM:12")
        time.sleep(0.15)
        if uart.read(1):
            raise AssertionError('recebido um resposta antes LF')
        uart.write(b'34\r\nTESTAR\nESTADO\n')
        conferir("OK:1234")
        conferir("PRONTO")
        conferir("ESTADO:PARADO,1234")
        trocar_mensagem("DEFINIR_RPM:0", "OK:0")
        trocar_mensagem("ESTADO", "ESTADO:PARADO,0")
        if uart.read(1):
            raise AssertionError('inesperado unsolicited saída')
    print(f"todos {verificacoes} resposta verificações aprovados.")


def principal():
    analisador = argparse.ArgumentParser(description=__doc__)
    analisador.add_argument("porta", help='Serial port, para example COM11')
    analisador.add_argument("--depurar", action="store_true",
                        help='Print o traceback para locate serial configuração falhas')
    analisador.add_argument("--prazo", type=float, default=2.0,
                        help='ler/escrever expiracao in segundos (padrão: 2)')
    argumentos = analisador.parse_args()
    if argumentos.prazo <= 0:
        analisador.error('--prazo deve ser positivo')
    try:
        executar(argumentos.porta, argumentos.prazo)
    except (serial.SerialException, AssertionError, OSError) as erro:
        if argumentos.depurar:
            traceback.print_exc()
        print(f"FALHOU: {erro}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(principal())
