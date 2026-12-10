"""Test sf-tools : l'exemple de la norme (tests/style/good/uart_tx.sv) simulé sur Icarus et Verilator avec
enregistrement des traces, puis relu par bin/wave_query.py : l'octet émis doit se retrouver dans chaque trace.

Vérifie de bout en bout : cocotb sur les deux simulateurs (Icarus compris, que les autres tests n'exercent
pas), l'emplacement des traces (dossier de build, comme dans templates/test_top.py) et wave_query.py sur de
vraies traces (FST d'Icarus, VCD de Verilator). Lancé par tests/run_tests.sh avec SF_TEST_BUILD.
"""

import json
import os
import subprocess
import sys
from pathlib import Path

import cocotb
import pytest
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, ReadOnly, RisingEdge

SF_ROOT = Path(__file__).resolve().parents[2]
CLK_DIV = 16
BYTE = 0xA5


@cocotb.test()
async def tc_send_byte(dut):
    """Émission d'un octet : bits relevés au milieu de chaque bit, LSB en premier."""
    cocotb.start_soon(Clock(dut.clk_i, 10, unit="ns").start())
    dut.rst_n_i.value = 0
    dut.valid_i.value = 0
    dut.data_i.value = 0
    await ClockCycles(dut.clk_i, 3)
    dut.rst_n_i.value = 1
    await RisingEdge(dut.clk_i)
    dut.data_i.value = BYTE
    dut.valid_i.value = 1
    await RisingEdge(dut.clk_i)
    dut.valid_i.value = 0
    while True:
        await RisingEdge(dut.clk_i)
        await ReadOnly()
        if int(dut.tx_o.value) == 0:
            break
    await ClockCycles(dut.clk_i, CLK_DIV // 2)
    bits = []
    for _ in range(8):
        await ClockCycles(dut.clk_i, CLK_DIV)
        await ReadOnly()
        bits.append(int(dut.tx_o.value))
    assert sum(b << i for i, b in enumerate(bits)) == BYTE
    await ClockCycles(dut.clk_i, 2 * CLK_DIV)


def wq(trace, *args):
    out = subprocess.run([sys.executable, "-I", str(SF_ROOT / "bin" / "wave_query.py"), str(trace), *args],
                         capture_output=True, text=True)
    r = json.loads(out.stdout)
    assert r["status"] == "ok", r
    return r


@pytest.mark.parametrize("sim", ["icarus", "verilator"])
def test_runner(sim):
    from cocotb_tools.runner import get_results, get_runner

    build_dir = Path(os.environ.get("SF_TEST_BUILD", "build")) / "uart_tx_example" / sim
    runner = get_runner(sim)
    runner.build(sources=[SF_ROOT / "tests" / "style" / "good" / "uart_tx.sv"], hdl_toplevel="uart_tx",
                 parameters={"CLK_DIV": CLK_DIV}, build_dir=build_dir,
                 build_args=["-Wno-fatal"] if sim == "verilator" else [], timescale=("1ns", "1ps"),
                 waves=True, always=True)
    results = runner.test(hdl_toplevel="uart_tx", test_module=Path(__file__).stem, test_dir=Path(__file__).parent,
                          build_dir=build_dir, waves=True, results_xml=str(build_dir / "results.xml"),
                          test_args=["--trace-file", str(build_dir / "dump.vcd")] if sim == "verilator" else [])
    n, fails = get_results(Path(results))
    assert fails == 0, f"{sim} : {fails}/{n} en échec"

    traces = sorted(build_dir.glob("*.fst")) + sorted(build_dir.glob("*.vcd"))
    assert traces, f"{sim} : aucune trace dans {build_dir}"
    trace = traces[0]
    start = wq(trace, "when", "tx_o == 0 and ready_o == 0")["hits"][0]["t_ns"]
    period = CLK_DIV * 10
    bits = [next(iter(wq(trace, "value", "tx_o", "--at", f"{start + period * (i + 1) + period / 2}ns")["values"].values()))["int"]
            for i in range(8)]
    assert sum(b << i for i, b in enumerate(bits)) == BYTE, f"{sim} : bits relus dans {trace.name} : {bits}"
