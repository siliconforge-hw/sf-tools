"""Test sf-tools : bin/wave_query.py sur une trace aux valeurs connues (tests/wave/sample.vcd), lue directement
en VCD et après conversion en FST (vcd2fst), pour valider les deux chemins. Python seul + vcd2fst/fst2vcd."""

import json
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

SF_ROOT = Path(__file__).resolve().parents[2]
WQ = SF_ROOT / "bin" / "wave_query.py"
VCD = SF_ROOT / "tests" / "wave" / "sample.vcd"


@pytest.fixture(scope="module", params=["vcd", "fst"])
def trace(request, tmp_path_factory):
    if request.param == "vcd":
        return VCD
    tool = shutil.which("vcd2fst") or str(Path.home() / "tools/oss-cad-suite/bin/vcd2fst")
    out = tmp_path_factory.mktemp("fst") / "sample.fst"
    subprocess.run([tool, str(VCD), str(out)], check=True, capture_output=True)
    return out


def q(trace, *args, rc=0):
    p = subprocess.run([sys.executable, "-I", str(WQ), str(trace), *args], capture_output=True, text=True)
    assert p.returncode == rc, p.stdout + p.stderr
    r = json.loads(p.stdout)
    assert r["schema"] == "sf-tools/wave/1"
    return r


def test_info(trace):
    r = q(trace, "info")
    assert (r["end_ns"], r["signals"], r["scopes"]) == (35.0, 6, ["tb"])


def test_signals_and_alias(trace):
    names = {s["name"]: s["width"] for s in q(trace, "signals")["signals"]}
    assert names["tb.u_dut.state_r[1:0]"] == 2 and names["tb.data_i[7:0]"] == 8
    # clk_i existe à deux niveaux avec le même code : nom court accepté, pas d'ambiguïté
    assert list(q(trace, "value", "clk_i", "--at", "6ns")["values"]) == ["tb.clk_i"]


def test_value(trace):
    v = q(trace, "value", "data_i", "busy_o", "--at", "12ns")["values"]
    assert v["tb.data_i[7:0]"] == {"bin": "01000001", "int": 65, "hex": "0x41"}
    assert v["tb.u_dut.busy_o"] == {"bin": "x", "int": None, "hex": None}
    assert q(trace, "value", "data_i", "--at", "5ns")["values"]["tb.data_i[7:0]"]["int"] is None


def test_changes(trace):
    ch = q(trace, "changes", "state_r", "--from", "20ns")["changes"]["tb.u_dut.state_r[1:0]"]
    assert [(c["t_ns"], c["int"]) for c in ch] == [(25.0, 2), (35.0, 0)]


def test_sample_takes_value_before_edge(trace):
    rows = q(trace, "sample", "busy_o", "state_r", "--clock", "clk_i")["rows"]
    got = [(r["t_ns"], r["values"]["tb.u_dut.busy_o"]["bin"], r["values"]["tb.u_dut.state_r[1:0]"]["bin"]) for r in rows]
    # à 15 ns, busy_o et state_r changent au front : les bascules voient encore l'ancienne valeur
    assert got == [(5.0, "x", "xx"), (15.0, "x", "xx"), (25.0, "1", "01"), (35.0, "0", "10")]


def test_when(trace):
    assert [h["t_ns"] for h in q(trace, "when", "busy_o == 1")["hits"]] == [15.0]
    assert [h["t_ns"] for h in q(trace, "when", "busy_o == 1", "--clock", "clk_i")["hits"]] == [25.0]
    assert [h["cycle"] for h in q(trace, "when", "state_r == 2 and busy_o == 0", "--clock", "clk_i")["hits"]] == [3]
    assert q(trace, "when", "data_i == 0x41 and rst_n_i")["hits"][0]["t_ns"] == 10.0


def test_errors(trace):
    r = q(trace, "value", "tx_o", "--at", "1ns", rc=1)
    assert r["status"] == "error" and "inconnu" in r["error"]
    assert "refusée" in q(trace, "when", "__import__('os')", rc=1)["error"]


def test_missing_file(tmp_path):
    assert q(tmp_path / "absent.vcd", "info", rc=2)["status"] == "error"


def test_verilator_rootio_is_not_ambiguous(tmp_path):
    """Verilator duplique les ports du top dans $rootio (autre code) : le nom court désigne le vrai signal."""
    f = tmp_path / "v.vcd"
    f.write_text("$timescale 1ps $end\n$scope module $rootio $end\n$var wire 1 ! tx_o $end\n$upscope $end\n"
                 "$scope module uart_tx $end\n$var wire 1 \" tx_o $end\n$upscope $end\n$enddefinitions $end\n"
                 "#0\n1!\n1\"\n#10\n0!\n0\"\n")
    r = q(f, "changes", "tx_o")
    assert list(r["changes"]) == ["uart_tx.tx_o"]
    assert q(f, "value", "$rootio.tx_o", "--at", "0")["values"]["$rootio.tx_o"]["int"] == 1   # chemin complet admis


def test_compact(trace):
    r = q(trace, "sample", "busy_o", "state_r", "--clock", "clk_i", "--compact")
    assert r["columns"] == ["cycle", "t_ns", "tb.u_dut.busy_o", "tb.u_dut.state_r[1:0]"]
    assert r["rows"] == [[0, 5.0, "x", "xx"], [1, 15.0, "x", "xx"], [2, 25.0, 1, 1], [3, 35.0, 0, 2]]
    w = q(trace, "when", "busy_o == 1", "--compact")
    assert (w["count"], w["columns"], w["rows"]) == (1, ["t_ns", "tb.u_dut.busy_o"], [[15.0, 1]])
    assert q(trace, "when", "state_r == 3", "--clock", "clk_i", "--compact")["rows"] == []
    # une ligne de texte par front
    out = subprocess.run([sys.executable, "-I", str(WQ), str(trace), "sample", "busy_o", "--clock", "clk_i", "--compact"],
                         capture_output=True, text=True).stdout
    assert '  [2, 25.0, 1],' in out.splitlines()
