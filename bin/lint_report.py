#!/usr/bin/env python3
"""Rapport JSON de lint.sh (schéma sf-tools/lint/1, docs/json-reports.md).

Les décisions (statut de chaque passe, échec global) viennent de lint.sh ; ce script n'en prend aucune.
Il relit les journaux des outils pour en extraire les messages (fichier, ligne, règle), et les écarts de
norme écrits en JSON par check_style.py.

Usage (appelé par lint.sh) :
  lint_report.py --log-dir DIR --top TOP --fail 0|1 --status verilator=ok ... [--param N=V]... --out FICHIER
"""

import argparse
import json
import re
import sys
from pathlib import Path

SF_ROOT = Path(__file__).resolve().parents[1]
V_BLOCKING = {"LATCH", "UNOPTFLAT", "MULTIDRIVEN", "USERERROR", "USERFATAL", "IMPLICIT"}
RE_VERILATOR = re.compile(r"^%(Error|Warning)(?:-([A-Z0-9_]+))?:\s*(?:([^:\s]+):(\d+):(?:(\d+):)?)?\s*(.*)$")
RE_ICARUS = re.compile(r"^(?:ERROR:\s*)?([^:\s]+):(\d+):\s*(?:(error|warning|sorry):\s*)?(.*)$")
RE_YOSYS_LOC = re.compile(r"^([^:\s]+\.s?v):(\d+):\s*(ERROR|Warning):\s*(.*)$")


def issue(tool, severity, message, rule=None, file=None, line=None, column=None, blocking=False):
    return {"tool": tool, "severity": severity, "rule": rule, "file": file,
            "line": int(line) if line else None, "column": int(column) if column else None,
            "message": message.strip(), "blocking": blocking}


def read(path):
    return path.read_text(errors="replace").splitlines() if path.is_file() else []


def verilator_issues(lines):
    out = []
    for l in lines:
        m = RE_VERILATOR.match(l)
        if not m or "Exiting due to" in l:
            continue
        kind, rule, f, ln, col, msg = m.groups()
        sev = "error" if kind == "Error" else "warning"
        out.append(issue("verilator", sev, msg, rule, f, ln, col, sev == "error" or rule in V_BLOCKING))
    return out


def icarus_issues(lines, status):
    out = []
    for l in lines:
        m = RE_ICARUS.match(l)
        if not m:
            continue
        f, ln, kind, msg = m.groups()
        # passe « non applicable » (code généré que Icarus ne compile pas) : messages ignorés
        sev = "ignored" if status == "na" else ("warning" if kind == "warning" else "error")
        out.append(issue("iverilog", sev, msg, None, f, ln, None, sev == "error" and status == "fail"))
    return out


def yosys_issues(lines):
    out, cells, drivers = [], None, {}
    for l in lines:
        m = RE_YOSYS_LOC.match(l)
        if m:
            f, ln, kind, msg = m.groups()
            out.append(issue("yosys", "error" if kind == "ERROR" else "warning", msg, None, f, ln, None, kind == "ERROR"))
        elif l.startswith("ERROR:"):
            out.append(issue("yosys", "error", l[len("ERROR:"):], None, blocking=True))
        elif "Latch inferred" in l or "found logic loop" in l:
            out.append(issue("yosys", "error", l, "LATCH" if "Latch" in l else "LOGIC_LOOP", blocking=True))
        elif "multiple conflicting drivers" in l or "Driver-driver conflict" in l:
            # un message par bit : regroupés plus bas, un écart par signal
            m2 = re.search(r"(?:for\s+)(\S+?)\.?\\?(\w+)\s*\[(\d+)\]", l) if "multiple" in l else \
                re.search(r"for\s+\\(\w+)\s*\[(\d+)\]", l)
            if m2:
                sig = (m2.group(1).rstrip("."), m2.group(2)) if "multiple" in l else (None, m2.group(1))
                bit = int(m2.groups()[-1])
                drivers.setdefault(sig[1], {"module": sig[0], "bits": set()})
                drivers[sig[1]]["bits"].add(bit)
                if sig[0]:
                    drivers[sig[1]]["module"] = sig[0]
        elif l.startswith("Warning:"):
            out.append(issue("yosys", "warning", l[len("Warning:"):]))
        m = re.search(r"Number of cells:?\s+(\d+)|^\s+(\d+) cells$", l)
        if m and cells is None:
            cells = int(m.group(1) or m.group(2))
    for sig, d in drivers.items():
        bits = sorted(d["bits"])
        span = f"{bits[0]}" if len(bits) == 1 else f"{bits[0]}..{bits[-1]}" if bits == list(range(bits[0], bits[-1] + 1)) \
            else ",".join(map(str, bits))
        name = f"{d['module']}.{sig}" if d["module"] else sig
        out.append(issue("yosys", "error", f"pilotes multiples sur {name} [{span}]", "MULTIDRIVEN", blocking=True))
    # les avertissements Yosys se répètent souvent à l'identique
    uniq, seen = [], set()
    for i in out:
        key = (i["severity"], i["file"], i["line"], i["message"])
        if key not in seen:
            seen.add(key)
            uniq.append(i)
    return uniq, cells


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--log-dir", required=True)
    ap.add_argument("--top", default="")
    ap.add_argument("--fail", type=int, required=True)
    ap.add_argument("--status", action="append", default=[])
    ap.add_argument("--param", action="append", default=[])
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    d = Path(a.log_dir)
    status = dict(s.split("=", 1) for s in a.status)

    issues = verilator_issues(read(d / "verilator.log"))
    issues += icarus_issues(read(d / "iverilog.log"), status.get("iverilog"))
    y_issues, cells = yosys_issues(read(d / "yosys.log"))
    issues += y_issues
    style_path = d / "style.json"
    if style_path.is_file():
        st = json.loads(style_path.read_text())
        if not st.get("checked"):
            status["style"] = "skipped"
        for i in st.get("issues", []):
            issues.append(issue("style", "style", i["message"], i["rule"], i["file"], i["line"], None, True))

    logs = {"verilator": "verilator.log", "iverilog": "iverilog.log", "yosys": "yosys.log", "style": "style.log"}
    report = {
        "schema": "sf-tools/lint/1",
        "sf_tools": (SF_ROOT / "VERSION").read_text().strip() if (SF_ROOT / "VERSION").is_file() else None,
        "top": a.top or None,
        "params": {k: int(v) for k, v in (p.split("=", 1) for p in a.param)},
        "status": "fail" if a.fail else "ok",
        "passes": {k: {"status": status.get(k, "skipped"),
                       "log": str(d / logs[k]) if (d / logs[k]).is_file() else None} for k in logs},
        "cells": cells,
        "summary": {
            "errors": sum(i["severity"] == "error" for i in issues),
            "ignored": sum(i["severity"] == "ignored" for i in issues),
            "warnings": sum(i["severity"] == "warning" for i in issues),
            "style": sum(i["severity"] == "style" for i in issues),
            "blocking": sum(i["blocking"] for i in issues),
        },
        "issues": issues,
    }
    Path(a.out).write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
