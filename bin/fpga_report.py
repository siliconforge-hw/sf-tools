#!/usr/bin/env python3
"""Rapport JSON d'une implémentation hors contexte Vivado (schéma sf-tools/fpga/1, docs/json-reports.md).

Lit les mesures écrites par fpga/ooc.tcl (ooc_metrics.env), le rapport d'utilisation, check_timing et le
journal de Vivado ; écrit <dossier>/fpga.json et affiche un résumé. Ne prend aucune décision au-delà de :
statut ok si le routage est fait et si les marges de setup et de hold sont positives ou nulles.
Code de sortie : 0 ok, 1 timing non respecté ou erreur.
"""

import argparse
import json
import re
import sys
from pathlib import Path

SF_ROOT = Path(__file__).resolve().parents[1]
RESOURCES = {  # nom dans report_utilization (7-series) -> clé du rapport
    "Slice LUTs": "lut", "LUT as Logic": "lut_logic", "LUT as Memory": "lut_memory",
    "Slice Registers": "ff", "F7 Muxes": "mux_f7", "F8 Muxes": "mux_f8",
    "Block RAM Tile": "bram", "DSPs": "dsp", "Bonded IOB": "iob", "BUFGCTRL": "bufg",
}


def metrics(path):
    out = {}
    if path.is_file():
        for line in path.read_text(errors="replace").splitlines():
            if "=" in line:
                k, v = line.split("=", 1)
                out[k.strip()] = v.strip()
    return out


def num(v):
    try:
        return float(v)
    except (TypeError, ValueError):
        return None


def utilization(path):
    res = {}
    if not path.is_file():
        return res
    for line in path.read_text(errors="replace").splitlines():
        m = re.match(r"^\|\s*([A-Za-z0-9 /_\-]+?)\*?\s*\|(.*)\|\s*$", line)
        if not m or m.group(1) not in RESOURCES or RESOURCES[m.group(1)] in res:
            continue
        cells = [c.strip() for c in m.group(2).split("|")]
        nums = [num(c.replace("<", "")) for c in cells]
        nums = [n for n in nums if n is not None]
        if len(nums) >= 3:
            res[RESOURCES[m.group(1)]] = {"used": nums[0], "available": nums[-2], "percent": nums[-1]}
    return res


def check_timing(path):
    """Problèmes relevés par check_timing : « N register/latch pins with no clock », etc."""
    out = {}
    if not path.is_file():
        return out
    for line in path.read_text(errors="replace").splitlines():
        m = re.match(r"^\s*(\d+)\.\s*checking\s+([a-z_]+)\s*\((\d+)\)", line)
        if m:
            out[m.group(2)] = int(m.group(3))
    return out


def log_messages(path):
    counts, critical = {"critical_warning": 0, "warning": 0, "error": 0}, []
    if path.is_file():
        for line in path.read_text(errors="replace").splitlines():
            if line.startswith("CRITICAL WARNING:"):
                counts["critical_warning"] += 1
                if len(critical) < 20:
                    critical.append(line[len("CRITICAL WARNING:"):].strip()[:300])
            elif line.startswith("WARNING:"):
                counts["warning"] += 1
            elif line.startswith("ERROR:"):
                counts["error"] += 1
                if len(critical) < 20:
                    critical.append(line.strip()[:300])
    return counts, critical


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", required=True)
    ap.add_argument("--set", default="default")
    ap.add_argument("--params", default="")
    ap.add_argument("--vivado-rc", type=int, default=0)
    ap.add_argument("--duration", type=int, default=None)
    a = ap.parse_args()
    d = Path(a.dir)
    m = metrics(d / "ooc_metrics.env")
    counts, messages = log_messages(d / "vivado.log")
    period = num(m.get("period_ns"))
    wns, whs = num(m.get("wns_ns")), num(m.get("whs_ns"))
    routed = m.get("stage") == "routed"
    if not routed:
        status = "error"
    elif wns is None or whs is None:
        status = "unconstrained"
    else:
        status = "ok" if wns >= 0 and whs >= 0 else "fail"
    fmax = round(1000.0 / (period - wns), 2) if routed and period and wns is not None and period - wns > 0 else None
    report = {
        "schema": "sf-tools/fpga/1",
        "sf_tools": (SF_ROOT / "VERSION").read_text().strip() if (SF_ROOT / "VERSION").is_file() else None,
        "flow": "ooc",
        "status": status,
        "top": m.get("top"),
        "part": m.get("part"),
        "param_set": a.set,
        "params": {k: int(v) for k, v in (p.split("=", 1) for p in a.params.split())},
        "period_ns": period,
        "clocks": int(m["clocks"]) if m.get("clocks", "").isdigit() else None,
        "xdc": None if m.get("xdc") in (None, "none") else m.get("xdc"),
        "timing": {
            "wns_ns": wns, "tns_ns": num(m.get("tns_ns")), "failing_endpoints": num(m.get("failing_endpoints")),
            "whs_ns": whs, "hold_failing_endpoints": num(m.get("hold_failing_endpoints")),
            "fmax_mhz_estimate": fmax,
            "critical_path": {"from": m.get("crit_from"), "to": m.get("crit_to"),
                              "logic_levels": num(m.get("crit_levels")), "data_delay_ns": num(m.get("crit_data_ns"))},
        },
        "check_timing": check_timing(d / "check_timing.rpt"),
        "utilization": utilization(d / "utilization.rpt"),
        "messages": counts,
        "critical_messages": messages,
        "error": m.get("error"),
        "vivado_exit_code": a.vivado_rc,
        "duration_s": a.duration,
        "reports": {k: str(d / f) for k, f in (("timing", "timing_summary.rpt"), ("critical_paths", "critical_paths.rpt"),
                                                ("utilization", "utilization.rpt"), ("methodology", "methodology.rpt"),
                                                ("log", "vivado.log")) if (d / f).is_file()},
    }
    (d / "fpga.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    u = report["utilization"]
    res = ", ".join(f"{k} {int(v['used'])}" for k, v in u.items() if k in ("lut", "ff", "bram", "dsp"))
    print(f"FPGA-OOC : {status} — WNS {wns} ns, WHS {whs} ns, Fmax ≈ {fmax} MHz ; {res} ; "
          f"{counts['critical_warning']} critical warning(s)  (rapport : {d / 'fpga.json'})")
    if status == "error":
        print(f"   {report['error'] or 'Vivado interrompu : voir ' + str(d / 'vivado.log')}")
    return 0 if status == "ok" else 1


if __name__ == "__main__":
    sys.exit(main())
