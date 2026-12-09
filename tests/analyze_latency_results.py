'Recalcular métricas da etapa 7.3.1 a partir dos CSVs preservados, sem acessar a serial.'
import argparse
import csv
import hashlib
import json
import math
from pathlib import Path
import statistics


def linhas(caminho):
    with caminho.open(newline='', encoding='utf-8-sig') as arquivo:
        dados = list(csv.DictReader(arquivo))
    # Compatibilidade de leitura com os registros históricos da versão 0.4.0.
    antigas = ('setpoint_rpm','speed_rpm','error_rpm','duty_cycle_pct','loop_time_ms','jitter_ms','real_time_s','work_time_ms','deadline_missed','feedback_age_ms','event','command','rtt_ms','status','requested_mode','high_resolution_active','elapsed_ms')
    novas = ('referencia_rpm','velocidade_rpm','erro_rpm','ciclo_ativo_pct','periodo_ciclo_ms','variacao_periodo_ms','tempo_real_s','tempo_trabalho_ms','prazo_perdido','idade_medicao_ms','evento','comando','ida_volta_ms','situacao','modo_solicitado','alta_resolucao_ativa','decorrido_ms')
    mapa = dict(zip(antigas,novas))
    valores = {'sample':'amostra','stopped':'parado','fault':'falha','timeout':'expiracao','error':'erro','legacy':'legado','high_resolution':'alta_resolucao'}
    for linha in dados:
        for antiga,nova in mapa.items():
            if antiga in linha:linha[nova]=linha.pop(antiga)
        for chave in ('evento','situacao','modo_solicitado'):
            if chave in linha:linha[chave]=valores.get(linha[chave],linha[chave])
    return dados


def distribuicao(valores):
    valores = sorted(valores)
    if not valores or not all(math.isfinite(x) for x in valores):
        raise ValueError('vazia ou não-finito measurement series')
    return dict(mean=statistics.mean(valores), median=statistics.median(valores),
                p95=valores[math.ceil(.95*len(valores))-1],
                p99=valores[math.ceil(.99*len(valores))-1], min=min(valores), max=max(valores))


def hil(caminho):
    dados = linhas(caminho)
    amostras = [{k: float(v) for k, v in row.items() if k != 'evento'}
               for row in dados if row['evento'] == 'amostra']
    if not amostras or not all(math.isfinite(x) for row in amostras for x in row.values()):
        raise ValueError(f'inválido amostras: {caminho}')
    referencia = amostras[0]['referencia_rpm']
    if any(row['referencia_rpm'] != referencia for row in amostras):
        raise ValueError('This analysis requires constant-referencia trials')
    duracao = amostras[-1]['tempo_real_s']
    fora = [i for i, row in enumerate(amostras) if abs(row['erro_rpm']) > .02*referencia]
    primeiro = fora[-1]+1 if fora else 0
    acomodacao = amostras[primeiro]['tempo_real_s'] if primeiro < len(amostras) else None
    if acomodacao is not None and duracao-acomodacao < 1:
        acomodacao = None
    cruzamentos = [next((row['tempo_real_s'] for row in amostras
                       if row['velocidade_rpm'] >= fraction*referencia), None) for fraction in (.1, .9)]
    subida = cruzamentos[1]-cruzamentos[0] if None not in cruzamentos and cruzamentos[1] > cruzamentos[0] else None
    cauda = [row['erro_rpm'] for row in amostras if row['tempo_real_s'] >= .8*duracao]
    return dict(file=caminho.name, samples=len(amostras), duration_s=duracao,
                period_ms=distribuicao([row['periodo_ciclo_ms'] for row in amostras]),
                work_ms=distribuicao([row['tempo_trabalho_ms'] for row in amostras]),
                prazos_perdidos=sum(int(row['prazo_perdido']) for row in amostras),
                rmse_rpm=math.sqrt(statistics.mean(row['erro_rpm']**2 for row in amostras)),
                rms_jitter_ms=math.sqrt(statistics.mean(row['variacao_periodo_ms']**2 for row in amostras)),
                max_feedback_window_ms=max(row['idade_medicao_ms'] for row in amostras),
                subida_s=subida, acomodacao_s=acomodacao,
                sobressinal_pct=max(0, (max(row['velocidade_rpm'] for row in amostras)-referencia)/referencia*100),
                erro_regime_rpm=statistics.mean(cauda) if acomodacao is not None and acomodacao <= .8*duracao else None,
                terminal_event=dados[-1]['evento'], terminal_duty=float(dados[-1]['ciclo_ativo_pct']))


def principal():
    analisador = argparse.ArgumentParser(description=__doc__)
    analisador.add_argument('--diretorio', type=Path, default=Path('supervisory/build/latency-731'))
    argumentos = analisador.parse_args()
    pasta = argumentos.diretorio
    # Verificar a identidade dos dados físicos originais, incluindo o JSON histórico.
    for item in json.loads((pasta/'original-results-sha256.json').read_text(encoding='utf-8-sig')):
        caminho = pasta.parent / Path(item['Path']).name
        if hashlib.sha256(caminho.read_bytes()).hexdigest().upper() != item['Hash'].upper():
            raise ValueError(f'Original resultado changed: {caminho}')
    resultado = dict(original_results_unchanged=True, serial={}, hil=[], clock={})
    nomes = [f'{etapa}-{ferramenta}' for etapa in ('before', 'after') for ferramenta in ('pascal', 'python')]
    if (pasta/'after-python-validation.csv').exists():
        nomes.append('after-python-validation')
    for nome in nomes:
        dados = linhas(pasta/f'{nome}.csv')
        resultado['serial'][nome] = {}
        for comando in dict.fromkeys(row['comando'] for row in dados):
            grupo = [row for row in dados if row['comando'] == comando]
            sucesso = [float(row['ida_volta_ms']) for row in grupo if row['situacao'] == 'ok']
            resultado['serial'][nome][comando] = dict(attempted=len(grupo), successes=len(sucesso),
                timeouts=sum(row['situacao'] == 'expiracao' for row in grupo),
                errors=sum(row['situacao'] == 'erro' for row in grupo), **distribuicao(sucesso))
    for caminho in sorted(pasta.glob('after-hil-*.csv')):
        resultado['hil'].append(hil(caminho))
    relogio = linhas(pasta/'clock-comparison.csv')
    for mode in ('legado', 'alta_resolucao'):
        grupo = [row for row in relogio if row['modo_solicitado'] == mode]
        resultado['clock'][mode] = dict(active=all(row['alta_resolucao_ativa'] == '1' for row in grupo),
                                    **distribuicao([float(row['decorrido_ms']) for row in grupo]))
    destino = pasta/'resultados-recalculados-pt.json'
    destino.write_text(json.dumps(resultado, indent=2, allow_nan=False)+'\n', encoding='utf-8')
    print(f'Original físico resultados inalterado. Recalculated métricas: {destino}')


if __name__ == '__main__':
    principal()
