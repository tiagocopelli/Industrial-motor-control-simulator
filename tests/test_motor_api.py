'Validar a ABI de 64 bits da DLL Fortran, o modelo físico, os erros e o CSV demonstrativo.'

import argparse
import csv
import ctypes as ct
import math
import os
from pathlib import Path
import subprocess
import sys
import unittest


RAIZ = Path(__file__).resolve().parents[1]
CAMINHO_DLL = RAIZ / "simulation/build/motor_simulator.dll"
PASTA_BIBLIOTECAS = Path(r"C:\msys64\ucrt64\bin")
OK, NOT_INITIALIZED, INVALID_ARGUMENT, NUMERICAL_ERROR, BUFFER_TOO_SMALL = range(5)


class Parametros(ct.Structure):
    _fields_ = [(nome, ct.c_double) for nome in (
        "tensao_nominal", "resistencia", "indutancia", "inercia", "atrito_viscoso",
        "constante_torque", "constante_fcem", "torque_carga")]

    @classmethod
    def padroes(cls):
        return cls(24, 2, .01, .001, .0001, .07, .07, 0)


class TestesAPIMotor(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if ct.sizeof(ct.c_void_p) != 8:
            raise RuntimeError('Use Python de 64 bits para a DLL UCRT64')
        cls.identificador_bibliotecas = os.add_dll_directory(str(PASTA_BIBLIOTECAS)) if os.name == "nt" else None
        cls.api = ct.CDLL(str(CAMINHO_DLL))
        signatures = {
            "motor_inicializar": [ct.c_void_p], "motor_reiniciar": [],
            "motor_avancar": [ct.c_double, ct.c_double],
            "motor_ler_rpm": [ct.c_void_p], "motor_ler_corrente": [ct.c_void_p],
            "motor_ler_torque": [ct.c_void_p], "motor_definir_carga": [ct.c_double],
            "motor_ler_versao": [ct.c_void_p, ct.c_size_t],
        }
        for nome, argumentos_api in signatures.items():
            funcao = getattr(cls.api, nome)
            funcao.argtypes = argumentos_api
            funcao.restype = ct.c_int

    @classmethod
    def tearDownClass(cls):
        if cls.identificador_bibliotecas is not None:
            cls.identificador_bibliotecas.close()

    def setUp(self):
        if self._testMethodName != "test_00_antes_inicializacao":
            self.assertEqual(self.api.motor_inicializar(None), OK)

    def medir(self, nome):
        valor = ct.c_double(123)
        self.assertEqual(getattr(self.api, nome)(ct.byref(valor)), OK)
        self.assertTrue(math.isfinite(valor.value))
        return valor.value

    def instantaneo(self):
        return tuple(self.medir(nome) for nome in ("motor_ler_rpm", "motor_ler_corrente", "motor_ler_torque"))

    def avancar(self, duty, segundos=10):
        for _ in range(round(segundos / .02)):
            self.assertEqual(self.api.motor_avancar(duty, .02), OK)

    def test_00_antes_inicializacao(self):
        self.assertEqual(self.api.motor_reiniciar(), NOT_INITIALIZED)
        self.assertEqual(self.api.motor_avancar(50, .02), NOT_INITIALIZED)
        self.assertEqual(self.api.motor_definir_carga(.1), NOT_INITIALIZED)
        for nome in ("motor_ler_rpm", "motor_ler_corrente", "motor_ler_torque"):
            valor = ct.c_double(123)
            self.assertEqual(getattr(self.api, nome)(ct.byref(valor)), NOT_INITIALIZED)
            self.assertEqual(valor.value, 123)
        version = ct.create_string_buffer(6)
        self.assertEqual(self.api.motor_ler_versao(version, len(version)), OK)
        self.assertEqual(version.value, b"0.2.0")

    def test_estado_inicial_e_estrutura(self):
        self.assertEqual(ct.sizeof(Parametros), 64)
        for i, (nome, _) in enumerate(Parametros._fields_):
            self.assertEqual(getattr(Parametros, nome).offset, i * 8)
        self.assertEqual(self.instantaneo(), (0, 0, 0))

    def test_tensao_zero(self):
        self.avancar(0, 2)
        self.assertEqual(self.instantaneo(), (0, 0, 0))

    def test_aceleracao_e_ciclo_ativo(self):
        speeds = []
        for duty in (25, 50, 100):
            self.assertEqual(self.api.motor_reiniciar(), OK)
            self.assertEqual(self.api.motor_avancar(duty, .02), OK)
            self.assertGreater(self.medir("motor_ler_rpm"), 0)
            self.avancar(duty)
            speeds.append(self.medir("motor_ler_rpm"))
        self.assertAlmostEqual(speeds[1], 2 * speeds[0], places=8)
        self.assertAlmostEqual(speeds[2], 2 * speeds[1], places=8)
        self.assertGreater(speeds[2], 3000)  # No artificial state saturation.

    def test_regime_analitico_e_carga(self):
        p = Parametros.padroes()
        for load in (0, .2):
            self.assertEqual(self.api.motor_definir_carga(load), OK)
            self.avancar(100)
            rpm, current, torque = self.instantaneo()
            omega = (p.constante_torque * p.tensao_nominal - p.resistencia * load) / (
                p.resistencia * p.atrito_viscoso + p.constante_torque * p.constante_fcem)
            expected_current = (p.tensao_nominal - p.constante_fcem * omega) / p.resistencia
            self.assertAlmostEqual(rpm, omega * 60 / (2 * math.pi), places=6)
            self.assertAlmostEqual(current, expected_current, places=7)
            self.assertAlmostEqual(torque, p.constante_torque * current, places=12)

    def test_transicao_carga(self):
        self.avancar(50)
        antes = self.instantaneo()
        self.assertEqual(self.api.motor_definir_carga(.1), OK)
        self.avancar(50)
        depois = self.instantaneo()
        self.assertLess(depois[0], antes[0])
        self.assertGreater(depois[1], antes[1])

    def test_reinicio_e_inicializacao(self):
        p = Parametros.padroes()
        p.torque_carga = .05
        self.assertEqual(self.api.motor_inicializar(ct.byref(p)), OK)
        self.assertEqual(self.api.motor_definir_carga(.2), OK)
        self.avancar(50, 1)
        self.assertEqual(self.api.motor_reiniciar(), OK)
        self.assertEqual(self.instantaneo(), (0, 0, 0))
        self.avancar(50)
        expected_w = (.07 * 12 - 2 * .05) / (2 * .0001 + .07 * .07)
        self.assertAlmostEqual(self.medir("motor_ler_rpm"), expected_w * 60 / (2 * math.pi), places=6)
        p.resistencia = 3
        self.assertEqual(self.api.motor_inicializar(ct.byref(p)), OK)
        self.assertEqual(self.instantaneo(), (0, 0, 0))

    def test_torque_externo_com_sinal(self):
        self.assertEqual(self.api.motor_definir_carga(.2), OK)
        self.avancar(0, 2)
        self.assertLess(self.medir("motor_ler_rpm"), 0)
        self.assertEqual(self.api.motor_reiniciar(), OK)
        self.assertEqual(self.api.motor_definir_carga(-.2), OK)
        self.avancar(0, 2)
        self.assertGreater(self.medir("motor_ler_rpm"), 0)
        self.assertLess(self.medir("motor_ler_corrente"), 0)

    def test_passos_e_cargas_invalidos_preservam_estado(self):
        self.avancar(50, .1)
        antes = self.instantaneo()
        for duty in (-1, 101, float("nan"), float("inf"), -float("inf")):
            with self.subTest(duty=duty):
                self.assertEqual(self.api.motor_avancar(duty, .02), INVALID_ARGUMENT)
                self.assertEqual(self.instantaneo(), antes)
        for dt in (-1, 0, 1.1, float("nan"), float("inf"), -float("inf")):
            with self.subTest(dt=dt):
                self.assertEqual(self.api.motor_avancar(50, dt), INVALID_ARGUMENT)
                self.assertEqual(self.instantaneo(), antes)
        for load in (float("nan"), float("inf"), -float("inf")):
            self.assertEqual(self.api.motor_definir_carga(load), INVALID_ARGUMENT)
            self.assertEqual(self.instantaneo(), antes)

    def test_validacao_todos_parametros(self):
        self.avancar(50, .1)
        antes = self.instantaneo()
        for nome, _ in Parametros._fields_:
            for invalid in (float("nan"), float("inf"), -float("inf")):
                p = Parametros.padroes()
                setattr(p, nome, invalid)
                with self.subTest(field=nome, value=invalid):
                    self.assertEqual(self.api.motor_inicializar(ct.byref(p)), INVALID_ARGUMENT)
                    self.assertEqual(self.instantaneo(), antes)
        for nome in ("tensao_nominal", "resistencia", "indutancia", "inercia",
                     "atrito_viscoso", "constante_torque", "constante_fcem"):
            p = Parametros.padroes()
            setattr(p, nome, -1)
            self.assertEqual(self.api.motor_inicializar(ct.byref(p)), INVALID_ARGUMENT)
        for nome in ("resistencia", "indutancia", "inercia", "constante_torque", "constante_fcem"):
            p = Parametros.padroes()
            setattr(p, nome, 0)
            self.assertEqual(self.api.motor_inicializar(ct.byref(p)), INVALID_ARGUMENT)
        p = Parametros.padroes()
        p.tensao_nominal = p.atrito_viscoso = 0
        self.assertEqual(self.api.motor_inicializar(ct.byref(p)), OK)

    def test_ponteiros_nulos_e_memorias_versao(self):
        for nome in ("motor_ler_rpm", "motor_ler_corrente", "motor_ler_torque"):
            self.assertEqual(getattr(self.api, nome)(None), INVALID_ARGUMENT)
        self.assertEqual(self.api.motor_ler_versao(None, 100), INVALID_ARGUMENT)
        memoria = ct.create_string_buffer(b"XXXXXXXX", 9)
        antes = memoria.raw
        self.assertEqual(self.api.motor_ler_versao(memoria, ct.c_size_t(-1).value), INVALID_ARGUMENT)
        self.assertEqual(memoria.raw, antes)
        for capacidade in (0, 1, 5):
            self.assertEqual(self.api.motor_ler_versao(memoria, capacidade), BUFFER_TOO_SMALL)
            self.assertEqual(memoria.raw, antes)
        self.assertEqual(self.api.motor_ler_versao(memoria, 6), OK)
        self.assertEqual(memoria.raw[:6], b"0.2.0\x00")
        self.assertEqual(memoria.raw[6:], antes[6:])

    def test_rigidez_e_valores_nao_finitos_falham_com_seguranca(self):
        p = Parametros.padroes()
        p.indutancia = 1e-8
        self.assertEqual(self.api.motor_inicializar(ct.byref(p)), OK)
        self.assertEqual(self.api.motor_avancar(100, .02), NUMERICAL_ERROR)
        self.assertEqual(self.instantaneo(), (0, 0, 0))
        p = Parametros.padroes()
        p.tensao_nominal = sys.float_info.max
        self.assertEqual(self.api.motor_inicializar(ct.byref(p)), OK)
        self.assertEqual(self.api.motor_avancar(100, .02), NUMERICAL_ERROR)
        self.assertEqual(self.instantaneo(), (0, 0, 0))

    def test_execucao_longa(self):
        self.avancar(100, 60)
        self.assertTrue(all(math.isfinite(valor) for valor in self.instantaneo()))

    def test_csv_demonstracao_e_argumentos(self):
        executable = CAMINHO_DLL.parent / "motor_simulator.exe"
        saida = CAMINHO_DLL.parent / "api-test-demo.csv"
        environment = os.environ.copy()
        environment["PATH"] = str(PASTA_BIBLIOTECAS) + os.pathsep + environment.get("PATH", "")
        completed = subprocess.run([str(executable), "--ciclo-ativo", "50", "--carga", ".1", "--duracao", "10",
                                    "--saida", str(saida)], capture_output=True, text=True,
                                   env=environment, timeout=30)
        self.assertEqual(completed.returncode, 0, completed.stdout + completed.stderr)
        with saida.open(newline="", encoding="ascii") as arquivo:
            reader = csv.DictReader(arquivo)
            self.assertEqual(reader.fieldnames, ["tempo_s", "ciclo_ativo_pct", "velocidade_rpm",
                                                 "corrente_a", "torque_nm", "torque_carga_nm"])
            linhas = [{key: float(valor) for key, valor in row.items()} for row in reader]
        self.assertEqual(len(linhas), 501)
        self.assertEqual(linhas[0]["tempo_s"], 0)
        self.assertEqual(linhas[-1]["tempo_s"], 10)
        self.assertTrue(all(math.isfinite(valor) for row in linhas for valor in row.values()))
        expected_w = (.07 * 12 - 2 * .1) / (2 * .0001 + .07 * .07)
        self.assertAlmostEqual(linhas[-1]["velocidade_rpm"], expected_w * 60 / (2 * math.pi), places=6)
        for argumentos_api in (("--ciclo-ativo", "nan"), ("--ciclo-ativo", "101"), ("--carga", "inf"),
                          ("--duracao", "0"), ("--duracao", "3601"), ("--ciclo-ativo", "1,2"),
                          ("--unknown", "1"), ("--ciclo-ativo",)):
            completed = subprocess.run([str(executable), *argumentos_api], capture_output=True,
                                       text=True, env=environment, timeout=10)
            self.assertNotEqual(completed.returncode, 0, argumentos_api)
        completed = subprocess.run([str(executable), "--duracao", ".025", "--saida", str(saida)],
                                   capture_output=True, text=True, env=environment, timeout=10)
        self.assertEqual(completed.returncode, 0, completed.stderr)
        with saida.open(newline="", encoding="ascii") as arquivo:
            linhas = list(csv.DictReader(arquivo))
        self.assertEqual(len(linhas), 3)
        self.assertEqual(float(linhas[-1]["tempo_s"]), .025)


def principal():
    global CAMINHO_DLL, PASTA_BIBLIOTECAS
    analisador = argparse.ArgumentParser(description=__doc__)
    analisador.add_argument("--dll", type=Path, default=CAMINHO_DLL)
    analisador.add_argument("--diretorio-bibliotecas", type=Path, default=PASTA_BIBLIOTECAS)
    argumentos = analisador.parse_args()
    CAMINHO_DLL = argumentos.dll.resolve()
    PASTA_BIBLIOTECAS = argumentos.diretorio_bibliotecas.resolve()
    if not CAMINHO_DLL.is_file():
        analisador.error('Compile simulation/build/motor_simulator.dll primeiro usando simulation/build.ps1')
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(TestesAPIMotor)
    resultado = unittest.TextTestRunner(verbosity=2).run(suite)
    return 0 if resultado.wasSuccessful() else 1


if __name__ == "__main__":
    sys.exit(principal())
