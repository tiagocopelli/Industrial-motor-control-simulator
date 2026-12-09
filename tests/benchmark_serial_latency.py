'Medição sequencial de ida e volta com pyserial e sondagem do receptor do firmware.'
import argparse
import csv
import ctypes
import math
from pathlib import Path
import statistics
import time
import serial

COMMANDS = {
    'TESTAR': 'PRONTO', 'VERSAO': 'VERSAO:0.5.0', 'ESTADO': 'ESTADO:PARADO,0',
    'MEDICAO:0': 'OK:MEDICAO:0', 'LER_SAIDA': 'SAIDA:0.000',
    'TELEMETRIA': 'TELEMETRIA:PARADO,0,0,0.000',
}


class QPC:
    def __init__(self):
        self.interface_nucleo = ctypes.WinDLL('kernel32', use_last_error=True)
        self.interface_nucleo.QueryPerformanceCounter.argtypes = [ctypes.POINTER(ctypes.c_longlong)]
        self.interface_nucleo.QueryPerformanceFrequency.argtypes = [ctypes.POINTER(ctypes.c_longlong)]
        valor = ctypes.c_longlong()
        if not self.interface_nucleo.QueryPerformanceFrequency(ctypes.byref(valor)) or valor.value <= 0:
            raise OSError('Contador de alta resolução indisponível')
        self.frequencia = valor.value

    def segundos(self):
        valor = ctypes.c_longlong()
        if not self.interface_nucleo.QueryPerformanceCounter(ctypes.byref(valor)):
            raise OSError('Falha no contador de alta resolução')
        return valor.value / self.frequencia


def percentil(valores, p):
    return sorted(valores)[max(0, math.ceil(len(valores) * p) - 1)]


def principal():
    analisador = argparse.ArgumentParser(description=__doc__)
    analisador.add_argument('--portaa', default='COM11')
    analisador.add_argument('--quantidade', type=int, default=100)
    analisador.add_argument('--prazo-ms', type=int, default=2000)
    analisador.add_argument('--saida', type=Path, required=True)
    analisador.add_argument('--sonda', action='store_true', help='comparar 5, 64, 128 e 256 byte bursts')
    argumentos = analisador.parse_args()
    if not 100 <= argumentos.quantidade <= 100000 or not 1 <= argumentos.prazo_ms <= 60000:
        analisador.error('Quantidade ou prazo inválidos')
    resumo = argumentos.saida.with_name(argumentos.saida.stem + '-summary.csv')
    if argumentos.saida.exists() or resumo.exists():
        analisador.error('Não é permitido substituir resultados existentes')
    relogio = QPC()
    uart = serial.serial_for_url(argumentos.porta, exclusive=True, do_not_open=True)
    uart.rts = False
    uart.dtr = False
    with uart:
        uart.baudrate = 115200
        uart.timeout = argumentos.prazo_ms / 1000
        uart.write_timeout = argumentos.prazo_ms / 1000
        time.sleep(2)
        uart.reset_input_buffer()

        def receber():
            bruto = uart.read_until(b'\n', size=1024)
            if not bruto.endswith(b'\n'):
                raise TimeoutError(f'Resposta incompleta: {bruto!r}')
            body = bruto[:-1]
            if body.endswith(b'\r'):
                body = body[:-1]
            return body.decode('ascii')

        def trocar_mensagem(comando, esperado):
            inicio = relogio.segundos()
            conteudo = comando.encode('ascii') + b'\n'
            sent_bytes = uart.write(conteudo)
            if sent_bytes != len(conteudo):
                raise OSError('Escrita serial incompleta')
            enviado = relogio.segundos()
            remaining = argumentos.prazo_ms / 1000 - (enviado - inicio)
            if remaining <= 0:
                raise TimeoutError('A escrita consumiu o prazo da troca serial')
            uart.timeout = remaining
            resposta = receber()
            termino = relogio.segundos()
            if resposta != esperado:
                raise ValueError(f'{comando}: {resposta!r} != {esperado!r}')
            return (termino-inicio)*1000, (enviado-inicio)*1000, (termino-enviado)*1000, resposta

        try:
            trocar_mensagem('PARAR', 'OK:PARAR')
            trocar_mensagem('DEFINIR_RPM:0', 'OK:0')
            trocar_mensagem('MEDICAO:0', 'OK:MEDICAO:0')
            if argumentos.sonda:
                with argumentos.saida.open('x', newline='') as arquivo:
                    writer = csv.writer(arquivo)
                    writer.writerow(['bytes_rajada','iteracao','primeira_resposta_ms','todas_respostas_ms','respostas'])
                    for comandos in (['TESTAR'], ['TESTAR']*12+['XYZ'], ['TESTAR']*24+['VERSAO'],
                                     ['TESTAR']*48+['VERSAO']*2):
                        conteudo = ('\n'.join(comandos)+'\n').encode('ascii')
                        for i in range(20):
                            uart.timeout = argumentos.prazo_ms / 1000
                            inicio = relogio.segundos()
                            assert uart.write(conteudo) == len(conteudo)
                            primeiro = None
                            for comando in comandos:
                                resposta = receber()
                                if primeiro is None:
                                    primeiro = relogio.segundos()
                                esperado = 'ERRO:COMANDO_DESCONHECIDO' if comando == 'XYZ' else COMMANDS[comando]
                                assert resposta == esperado, resposta
                            fim = relogio.segundos()
                            writer.writerow([len(conteudo),i+1,(primeiro-inicio)*1000,(fim-inicio)*1000,len(comandos)])
                        arquivo.flush()
                        print(f'Burst {len(conteudo)} bytes: concluído 20 probes', flush=True)
                return
            with argumentos.saida.open('x', newline='') as raw_stream, resumo.open('x', newline='') as stats_stream:
                bruto = csv.writer(raw_stream)
                stats = csv.writer(stats_stream)
                bruto.writerow(['comando','iteracao','ida_volta_ms','escrita_ms','recepcao_ms','situacao','resposta'])
                stats.writerow(['comando','tentativas','sucessos','expiracoes','erros','media_ms','mediana_ms',
                                'p95_ms','p99_ms','minimo_ms','maximo_ms'])
                for comando, esperado in COMMANDS.items():
                    for _ in range(5):
                        trocar_mensagem(comando, esperado)
                    valores, timeouts, errors = [], 0, 0
                    falha = None
                    for i in range(argumentos.quantidade):
                        inicio = relogio.segundos()
                        try:
                            rtt, escrita, leitura, resposta = trocar_mensagem(comando, esperado)
                            valores.append(rtt)
                            bruto.writerow([comando,i+1,rtt,escrita,leitura,'ok',resposta])
                        except Exception as erro:
                            falha = erro
                            if isinstance(erro, (TimeoutError,serial.SerialTimeoutException)):
                                timeouts += 1
                            else:
                                errors += 1
                            bruto.writerow([comando,i+1,(relogio.segundos()-inicio)*1000,'','',
                                          'expiracao' if timeouts else 'erro',str(erro)])
                            break
                    numeros = ([statistics.mean(valores),statistics.median(valores),percentil(valores,.95),
                                percentil(valores,.99),min(valores),max(valores)] if valores else ['N/D']*6)
                    stats.writerow([comando,len(valores)+timeouts+errors,len(valores),timeouts,errors,*numeros])
                    raw_stream.flush()
                    stats_stream.flush()
                    print(comando, 'n=',len(valores),'mean/median/p95/p99/min/max=',numeros,
                          'expiracoes=',timeouts,'erros=',errors,flush=True)
                    if falha:
                        raise falha  # No reconnect, replay or stale-resposta reuse.
        finally:
            try:
                trocar_mensagem('PARAR', 'OK:PARAR')
            except Exception:
                pass


if __name__ == '__main__':
    principal()
