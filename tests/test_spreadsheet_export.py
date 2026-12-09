"""Verifica a exportação Pascal e a integridade dos dados do arquivo XLSX."""
import csv
import hashlib
import pathlib
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
import zipfile

RAIZ = pathlib.Path(__file__).resolve().parents[1]
EXECUTAVEL = RAIZ / "supervisory/build/test_spreadsheet_export.exe"
CABECALHO = "tempo_s,referencia_rpm,velocidade_rpm,erro_rpm,ciclo_ativo_pct,corrente_a,torque_motor_nm,torque_carga_nm,periodo_ciclo_ms,variacao_periodo_ms,tempo_real_s,tempo_trabalho_ms,atraso_prazo_ms,prazo_perdido,medicao_rpm,idade_medicao_ms,evento"
S = {"s": "http://schemas.openxmlformats.org/spreadsheetml/2006/main"}
C = {"c": "http://schemas.openxmlformats.org/drawingml/2006/chart"}


class TestesPlanilha(unittest.TestCase):
    def setUp(self):
        self.pasta = tempfile.TemporaryDirectory(dir=RAIZ / "supervisory/build")
        self.addCleanup(self.pasta.cleanup)
        self.destino = pathlib.Path(self.pasta.name) / "Relatório com acentuação.xlsx"
        self.origem = pathlib.Path(self.pasta.name) / "Sessão original.csv"
        self.origem.write_text(CABECALHO + "\n" +
            "0.02,1500,55.25,1444.75,100,10.5,0.735,0,20,0,0.02,8,0,0,0,10,amostra\n" +
            "0.04,1500,200,1300,90,9.5,0.665,0,21,1,0.041,9,1,1,55,11,amostra\n" +
            "0.04,1500,200,1300,0,9.5,0.665,0,21,1,0.041,9,1,0,55,11,parado\n",
            encoding="utf-8")

    def exportar(self, origem=None, destino=None):
        return subprocess.run([str(EXECUTAVEL), str(origem or self.origem), str(destino or self.destino)],
                              capture_output=True, timeout=60)

    def test_dados_estilos_graficos_e_relacoes(self):
        resumo_original = hashlib.sha256(self.origem.read_bytes()).digest()
        resultado = self.exportar()
        self.assertEqual(resultado.returncode, 0, resultado.stderr)
        with self.origem.open(encoding="utf-8", newline="") as arquivo:
            registros = list(csv.reader(arquivo))[1:]
        with zipfile.ZipFile(self.destino) as pacote:
            self.assertIsNone(pacote.testzip())
            for nome in pacote.namelist():
                ET.fromstring(pacote.read(nome))
            dados = ET.fromstring(pacote.read("xl/worksheets/sheet2.xml"))
            linhas = dados.findall("s:sheetData/s:row", S)
            self.assertEqual(len(linhas), len(registros) + 1)
            self.assertEqual(linhas[0].findall("s:c", S)[1].find("s:is/s:t", S).text, "Referência (RPM)")
            for linha, registro in zip(linhas[1:], registros):
                celulas = linha.findall("s:c", S)
                self.assertEqual(len(celulas), 17)
                for celula, valor in zip(celulas[:16], registro[:16]):
                    self.assertAlmostEqual(float(celula.find("s:v", S).text), float(valor), delta=abs(float(valor))*1e-14+1e-12)
                    self.assertIsNone(celula.find("s:f", S))
                self.assertEqual(celulas[16].find("s:is/s:t", S).text, registro[16])
            self.assertEqual(dados.find("s:sheetViews/s:sheetView/s:pane", S).get("state"), "frozen")
            tabela = ET.fromstring(pacote.read("xl/tables/table1.xml"))
            self.assertEqual(tabela.get("ref"), f"A1:Q{len(registros)+1}")
            self.assertEqual(len(tabela.findall("s:tableColumns/s:tableColumn", S)), 17)
            self.assertIsNotNone(tabela.find("s:autoFilter", S))
            for indice, coluna in enumerate((2, 4, 5, 6), 1):
                grafico = ET.fromstring(pacote.read(f"xl/charts/chart{indice}.xml"))
                series = grafico.findall(".//c:scatterChart/c:ser", C)
                self.assertEqual(len(series), 2 if indice == 1 else 1)
                for serie in series:
                    eixo_x = serie.findall("c:xVal/c:numRef/c:numCache/c:pt/c:v", C)
                    self.assertEqual([float(p.text) for p in eixo_x],
                                     [float(r[10]) for r in registros])
                valores = series[0].findall("c:yVal/c:numRef/c:numCache/c:pt/c:v", C)
                for valor, registro in zip(valores, registros):
                    self.assertAlmostEqual(float(valor.text), float(registro[coluna]), delta=abs(float(registro[coluna]))*1e-14+1e-12)
            # Toda relação interna deve apontar para uma parte existente no pacote.
            import posixpath
            for nome in pacote.namelist():
                if not nome.endswith(".rels"):
                    continue
                base = posixpath.dirname(posixpath.dirname(nome)) if nome != "_rels/.rels" else ""
                for relacao in ET.fromstring(pacote.read(nome)):
                    alvo = posixpath.normpath(posixpath.join(base, relacao.get("Target")))
                    self.assertIn(alvo, pacote.namelist())
        self.assertEqual(hashlib.sha256(self.origem.read_bytes()).digest(), resumo_original)

    def test_nao_sobrescrever(self):
        self.destino.write_bytes(b"preservar")
        self.assertNotEqual(self.exportar().returncode, 0)
        self.assertEqual(self.destino.read_bytes(), b"preservar")

    def test_entrada_invalida_nao_cria_destino(self):
        texto = self.origem.read_text(encoding="utf-8")
        cabecalho, linha, *_ = texto.splitlines()
        casos = ["", cabecalho + "\n", "cabecalho_incorreto\n1,2\n",
                 cabecalho + "\n1,2\n"]
        for invalido in ("NaN", "Infinity", "=1+1", "abc"):
            campos = linha.split(",")
            campos[2] = invalido
            casos.append(cabecalho + "\n" + ",".join(campos) + "\n")
        for indice, conteudo in enumerate(casos):
            with self.subTest(indice=indice):
                origem = pathlib.Path(self.pasta.name) / "invalido.csv"
                origem.write_text(conteudo, encoding="utf-8")
                self.assertNotEqual(self.exportar(origem).returncode, 0)
                self.assertFalse(self.destino.exists())

    def test_uma_amostra_e_locale(self):
        linhas = self.origem.read_text(encoding="utf-8").splitlines()
        origem = pathlib.Path(self.pasta.name) / "única.csv"
        origem.write_text("\n".join(linhas[:2]) + "\n", encoding="utf-8")
        self.assertEqual(self.exportar(origem).returncode, 0)
        with zipfile.ZipFile(self.destino) as pacote:
            grafico = ET.fromstring(pacote.read("xl/charts/chart1.xml"))
            for contagem in grafico.findall(".//c:ptCount", C):
                self.assertEqual(contagem.get("val"), "1")


if __name__ == "__main__":
    unittest.main(verbosity=2)
