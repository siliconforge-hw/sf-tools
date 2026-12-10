#!/usr/bin/env python3
"""Résumé JSON des simulations cocotb (schéma sf-tools/sim/1, docs/json-reports.md).

Rassemble les résultats JUnit écrits par cocotb (results.xml, un par construction : simulateur et
configuration) sous un dossier de build, en un seul rapport : totaux, et pour chaque configuration la
liste des tests avec statut, durée simulée, graine aléatoire et message d'échec.

Usage : sim_report.py [--build build/cocotb] [--out build/cocotb/sim_report.json]
Code de sortie : 0 si aucun échec, 1 si un test échoue, 2 si aucun résultat n'est trouvé.
"""

import argparse
import json
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

SF_ROOT = Path(__file__).resolve().parents[1]


def testcases(xml_path):
    """Tests d'un fichier JUnit de cocotb, ou None si ce n'est pas un rapport de tests."""
    try:
        root = ET.parse(xml_path).getroot()
    except ET.ParseError:
        return None
    if root.tag not in ("testsuites", "testsuite"):
        return None
    out = []
    for tc in root.iter("testcase"):
        props = {p.get("name"): p.get("value") for p in tc.iter("property")}
        status, message = "pass", None
        for tag, st in (("failure", "fail"), ("error", "fail"), ("skipped", "skip")):
            el = tc.find(tag)
            if el is not None:
                status = st
                message = (el.get("message") or el.text or "").strip()[:2000] or None
                break
        seed = props.get("random_seed")
        out.append({
            "module": tc.get("classname"),
            "name": tc.get("name"),
            "status": status,
            "time_s": float(tc.get("time") or 0),
            "sim_time": float(props["sim_time_duration"]) if props.get("sim_time_duration") else None,
            "sim_time_unit": props.get("sim_time_unit"),
            "seed": int(seed) if seed and seed.lstrip("-").isdigit() else None,
            "message": message,
        })
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--build", default="build/cocotb")
    ap.add_argument("--out", default=None, help="défaut : <build>/sim_report.json")
    a = ap.parse_args()
    build = Path(a.build)
    out = Path(a.out) if a.out else build / "sim_report.json"
    runs = []
    for xml_path in sorted(build.rglob("*.xml")) if build.is_dir() else []:
        tests = testcases(xml_path)
        if tests is None or not tests:
            continue
        runs.append({
            "run": str(xml_path.parent.relative_to(build)) if xml_path.parent != build else ".",
            "results": str(xml_path),
            "tests": len(tests),
            "pass": sum(t["status"] == "pass" for t in tests),
            "fail": sum(t["status"] == "fail" for t in tests),
            "skip": sum(t["status"] == "skip" for t in tests),
            "testcases": tests,
        })
    total = {k: sum(r[k] for r in runs) for k in ("tests", "pass", "fail", "skip")}
    status = "empty" if not runs else ("fail" if total["fail"] else "ok")
    report = {
        "schema": "sf-tools/sim/1",
        "sf_tools": (SF_ROOT / "VERSION").read_text().strip() if (SF_ROOT / "VERSION").is_file() else None,
        "status": status,
        "summary": total,
        "runs": runs,
        "failures": [{"run": r["run"], "module": t["module"], "name": t["name"], "seed": t["seed"], "message": t["message"]}
                     for r in runs for t in r["testcases"] if t["status"] == "fail"],
    }
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    print(f"SIM : {status} — {total['tests']} test(s), {total['pass']} PASS, {total['fail']} FAIL, "
          f"{total['skip']} SKIP sur {len(runs)} exécution(s)  (rapport : {out})")
    return {"ok": 0, "fail": 1, "empty": 2}[status]


if __name__ == "__main__":
    sys.exit(main())
