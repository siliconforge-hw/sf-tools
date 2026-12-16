#!/usr/bin/env python3
"""Interroger des formes d'onde (.vcd, .fst) et répondre en JSON (schéma sf-tools/wave/1, docs/json-reports.md).

Usage : wave_query.py FICHIER COMMANDE [options]
  info                                    unité de temps, fin de la trace, nombre de signaux
  signals [--grep REGEX]                  signaux (nom complet, largeur)
  value SIG... --at T                     valeur des signaux à l'instant T (après les changements de T)
  changes SIG... [--from T] [--to T]      transitions des signaux sur la fenêtre
  sample SIG... --clock CLK [--edge rise|fall] [--from T] [--to T]
                                          valeurs vues par les bascules à chaque front : valeur juste avant le front
  when EXPR [--clock CLK [--edge E]] [--from T] [--to T]
                                          instants où EXPR est vraie : à chaque front de CLK, sinon à chaque changement
  Options communes : --max N (nombre de lignes de résultat, défaut 200).
  --compact (sample, when) : tableau « columns » / « rows », une ligne de texte par front, valeur entière
                             (ou chaîne binaire si un bit vaut x ou z).

Signaux : nom complet (top.u_tx.busy_o) ou fin de nom sans ambiguïté (busy_o, u_tx.busy_o).
Temps : avec unité (1500ns, 1.5us, 20ps) ou en unités du fichier (1500).
EXPR : expression Python sur les signaux, ex. « tx_o == 0 and busy_o == 1 », « state_r == 2 », « (irq_o & 1) ».
       Un signal à x ou z vaut None : une comparaison qui le met en jeu est fausse.
Valeurs : "bin" (chaîne du fichier, x/z compris), "int" (ou null si x/z), "hex".
FST : converti à la volée par fst2vcd (variable FST2VCD, sinon fst2vcd du PATH ou d'OSS CAD Suite).
Code de sortie : 0 réponse, 1 requête invalide (signal inconnu, ambigu…), 2 fichier illisible.
Bibliothèque standard seule : lancer avec python3 -I.
"""

import argparse
import json
import keyword
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

UNITS = {"s": 1e15, "ms": 1e12, "us": 1e9, "ns": 1e6, "ps": 1e3, "fs": 1.0}  # en fs


class QueryError(Exception):
    pass


# ---------------------------------------------------------------------- lecture
def open_lines(path):
    p = Path(path)
    if not p.is_file():
        raise FileNotFoundError(f"{path} : fichier introuvable")
    if p.suffix == ".fst":
        tool = os.environ.get("FST2VCD") or shutil.which("fst2vcd") \
            or str(Path.home() / "tools" / "oss-cad-suite" / "bin" / "fst2vcd")
        if not shutil.which(tool) and not Path(tool).is_file():
            raise FileNotFoundError("fst2vcd introuvable (variable FST2VCD, ou GTKWave / OSS CAD Suite)")
        proc = subprocess.Popen([tool, str(p)], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
                                errors="replace")
        return proc.stdout
    return open(p, errors="replace")


class Header:
    def __init__(self):
        self.timescale_fs = 1e3      # défaut VCD : 1 ps
        self.timescale = "1ps"
        self.signals = {}            # nom complet -> (code, largeur, type)


def parse_header(lines):
    """Lit la déclaration jusqu'à $enddefinitions ; renvoie (Header, itérateur sur la suite)."""
    h, scope = Header(), []
    it = iter(lines)
    buf = []
    for line in it:
        buf.extend(line.split())
        while buf:
            kw = buf[0]
            if not kw.startswith("$"):
                buf.pop(0)
                continue
            if "$end" not in buf[1:] and kw != "$end":
                break                                   # commande sur plusieurs lignes : lire la suite
            j = buf.index("$end", 1) if kw != "$end" else 0
            args, buf = buf[1:j], buf[j + 1:]
            if kw == "$timescale":
                m = re.fullmatch(r"(\d+)\s*(s|ms|us|ns|ps|fs)", "".join(args))
                if m:
                    h.timescale_fs = int(m.group(1)) * UNITS[m.group(2)]
                    h.timescale = m.group(1) + m.group(2)
            elif kw == "$scope" and len(args) >= 2:
                scope.append(args[1])
            elif kw == "$upscope":
                scope.pop()
            elif kw == "$var" and len(args) >= 4:
                vtype, width, code, ref = args[0], int(args[1]), args[2], args[3]
                if len(args) >= 5 and args[4].startswith("["):
                    ref += args[4]
                name = ".".join(scope + [ref])
                h.signals[name] = (code, width, vtype)
            elif kw == "$enddefinitions":
                return h, it
    return h, it


def body_events(rest, codes):
    """(temps, code, valeur) des changements des codes demandés (None : tous les temps, aucune valeur)."""
    t = 0
    for line in rest:
        line = line.strip()
        if not line:
            continue
        c = line[0]
        if c == "#":
            t = int(line[1:])
            yield t, None, None
        elif c in "01xzXZ" and len(line) > 1:
            code = line[1:]
            if codes is None or code in codes:
                yield t, code, c.lower()
        elif c in "bBrR":
            parts = line.split()
            if len(parts) == 2 and (codes is None or parts[1] in codes):
                yield t, parts[1], parts[0][1:].lower()


# ---------------------------------------------------------------------- valeurs et noms
def fmt(v, width):
    if v is None:
        return {"bin": None, "int": None, "hex": None}
    if len(v) < width:                  # VCD : extension à gauche par 0, ou par x/z si le bit de tête l'est
        v = (v[0] if v[0] in "xz" else "0") * (width - len(v)) + v
    if re.fullmatch(r"[01]+", v):
        n = int(v, 2)
        return {"bin": v, "int": n, "hex": f"0x{n:0{max(1, (width + 3) // 4)}x}"}
    return {"bin": v, "int": None, "hex": None}


def to_int(v):
    return int(v, 2) if v is not None and re.fullmatch(r"[01]+", v) else None


def resolve(h, name):
    if name in h.signals:
        return name
    cands = [n for n in h.signals if n.endswith("." + name) or re.sub(r"\[.*\]$", "", n).endswith("." + name)
             or re.sub(r"\[.*\]$", "", n) == name]
    # Verilator duplique les ports du top dans une pseudo-hiérarchie ($rootio, $root) : le vrai nom l'emporte
    real = [c for c in cands if not c.startswith("$")]
    if real and len(real) < len(cands):
        cands = real
    if len(cands) == 1:
        return cands[0]
    # alias d'un même signal (même code) sur plusieurs niveaux de hiérarchie : on garde le plus court
    if cands and len({h.signals[c][0] for c in cands}) == 1:
        return min(cands, key=len)
    if not cands:
        close = [n for n in h.signals if name.split(".")[-1] in n][:10]
        raise QueryError(f"signal inconnu : {name}" + (f" (proches : {', '.join(close)})" if close else ""))
    raise QueryError(f"signal ambigu : {name} ({', '.join(sorted(cands)[:10])})")


def parse_time(text, h):
    if text is None:
        return None
    m = re.fullmatch(r"\s*([\d.]+)\s*(s|ms|us|ns|ps|fs)?\s*", text)
    if not m:
        raise QueryError(f"temps invalide : {text} (ex. 1500ns, 1.5us, 1500)")
    if m.group(2) is None:
        return int(float(m.group(1)))
    return int(round(float(m.group(1)) * UNITS[m.group(2)] / h.timescale_fs))


def t_ns(t, h):
    return round(t * h.timescale_fs / 1e6, 6)


# ---------------------------------------------------------------------- commandes
def load(path, names):
    """En-tête, noms résolus, et liste des changements des signaux demandés."""
    lines = open_lines(path)
    h, rest = parse_header(lines)
    full = [resolve(h, n) for n in names]
    codes = {h.signals[n][0] for n in full}
    return h, full, rest, codes


def cmd_info(a):
    h, rest = parse_header(open_lines(a.file))
    end = 0
    for t, _, _ in body_events(rest, set()):
        end = t
    return {"timescale": h.timescale, "end": end, "end_ns": t_ns(end, h), "signals": len(h.signals),
            "scopes": sorted({n.split(".")[0] for n in h.signals})}


def cmd_signals(a):
    h, _ = parse_header(open_lines(a.file))
    rx = re.compile(a.grep) if a.grep else None
    out = [{"name": n, "width": w, "type": ty} for n, (c, w, ty) in sorted(h.signals.items()) if not rx or rx.search(n)]
    return {"count": len(out), "truncated": len(out) > a.max, "signals": out[:a.max]}


def cmd_value(a):
    h, full, rest, codes = load(a.file, a.signals)
    at = parse_time(a.at, h)
    cur = {}
    for t, code, v in body_events(rest, codes):
        if t > at:
            break
        if code is not None:
            cur[code] = v
    return {"at": at, "at_ns": t_ns(at, h), "values": {n: fmt(cur.get(h.signals[n][0]), h.signals[n][1]) for n in full}}


def cmd_changes(a):
    h, full, rest, codes = load(a.file, a.signals)
    lo, hi = parse_time(a.from_, h), parse_time(a.to, h)
    by_code = {h.signals[n][0]: n for n in full}
    out, n_total = {n: [] for n in full}, 0
    for t, code, v in body_events(rest, codes):
        if hi is not None and t > hi:
            break
        if code is None or (lo is not None and t < lo):
            continue
        n_total += 1
        if n_total <= a.max:
            name = by_code[code]
            out[name].append({"t": t, "t_ns": t_ns(t, h), **fmt(v, h.signals[name][1])})
    return {"from": lo, "to": hi, "truncated": n_total > a.max, "changes": out}


def edge_samples(h, rest, codes, clk_code, edge, lo, hi):
    """(temps du front, valeurs juste avant le front) pour chaque front de l'horloge."""
    cur, prev_t, pending, prev_clk = {}, None, {}, None
    for t, code, v in body_events(rest, codes | {clk_code}):
        if prev_t is not None and t != prev_t:
            cur.update(pending)
            pending = {}
        prev_t = t
        if code is None:
            continue
        if code == clk_code:
            old = cur.get(clk_code, prev_clk)
            if old is not None and old != v and ((edge == "rise" and old == "0" and v == "1")
                                                  or (edge == "fall" and old == "1" and v == "0")):
                if (lo is None or t >= lo) and (hi is None or t <= hi):
                    yield t, dict(cur)          # valeurs avant les changements de cet instant
                if hi is not None and t > hi:
                    return
            prev_clk = v
        pending[code] = v
    return


def cmd_sample(a):
    h, full, rest, codes = load(a.file, a.signals)
    clk = resolve(h, a.clock)
    clk_code = h.signals[clk][0]
    lo, hi = parse_time(a.from_, h), parse_time(a.to, h)
    rows, n = [], 0
    for cycle, (t, vals) in enumerate(edge_samples(h, rest, codes, clk_code, a.edge, lo, hi)):
        n += 1
        if n > a.max:
            continue
        rows.append({"cycle": cycle, "t": t, "t_ns": t_ns(t, h),
                     "values": {nm: fmt(vals.get(h.signals[nm][0]), h.signals[nm][1]) for nm in full}})
    return {"clock": clk, "edge": a.edge, "sampled": "valeur juste avant le front (vue par les bascules)",
            "truncated": n > a.max, "rows": rows}


def compact(result):
    """Réponse de sample / when en tableau : noms donnés une fois (columns), puis une liste par ligne (rows)."""
    rows = result.pop("rows", None)
    if rows is None:
        rows = result.pop("hits")
    names = list(rows[0]["values"]) if rows else []
    lead = ["cycle", "t_ns"] if rows and "cycle" in rows[0] else ["t_ns"]
    result["columns"] = lead + names
    result["rows"] = [[r[k] for k in lead] + [v["int"] if v["int"] is not None else v["bin"] for v in r["values"].values()]
                      for r in rows]
    return result


def dump(payload):
    """JSON indenté ; les lignes d'un tableau compact tiennent chacune sur une ligne de texte."""
    if "columns" not in payload:
        return json.dumps(payload, ensure_ascii=False, indent=1)
    rows = payload.pop("rows")
    head = json.dumps(payload, ensure_ascii=False, indent=1)[:-2]
    body = ",\n".join("  " + json.dumps(r, ensure_ascii=False) for r in rows)
    return head + ',\n "rows": [' + ("\n" + body + "\n ]" if rows else "]") + "\n}"


# Jetons d'une expression : nombres (0x41, 0b101, 12) avant les noms, pour ne pas lire « x41 » comme un signal
RE_EXPR_TOKEN = re.compile(r"(?P<num>0[xX][0-9a-fA-F_]+|0[bB][01_]+|0[oO][0-7_]+|\d[\d_]*(?:\.\d+)?)"
                           r"|(?P<name>[A-Za-z_][\w$]*(?:\.[A-Za-z_][\w$]*)*(?:\[\d+(?::\d+)?\])?)")


def compile_expr(expr, h):
    """Remplace chaque nom de signal par v[i] ; renvoie (code compilé, noms résolus)."""
    # contrôle avant toute résolution : pas de dunder, de chaîne ni de mot-clé dangereux
    if re.search(r"__|['\"]|\b(import|lambda|exec|eval|open|getattr|globals|locals)\b", expr):
        raise QueryError("expression refusée : seuls des signaux, des nombres et des opérateurs sont admis")
    names, out, pos = [], [], 0
    for m in RE_EXPR_TOKEN.finditer(expr):
        word = m.group("name")
        if word is None or keyword.iskeyword(word) or word in ("True", "False", "None"):
            continue
        full = resolve(h, word)
        if full not in names:
            names.append(full)
        out.append(expr[pos:m.start()] + f"v[{names.index(full)}]")
        pos = m.end()
    out.append(expr[pos:])
    return compile("".join(out), "<expr>", "eval"), names


def cmd_when(a):
    h, _ = parse_header(open_lines(a.file))
    code_obj, names = compile_expr(a.expr, h)
    h, full, rest, codes = load(a.file, names)

    def true_at(vals):
        v = [to_int(vals.get(h.signals[n][0])) for n in names]
        try:
            return bool(eval(code_obj, {"__builtins__": {}}, {"v": v}))
        except TypeError:
            return False                    # un signal à x/z (None) dans une opération

    lo, hi = parse_time(a.from_, h), parse_time(a.to, h)
    hits, n = [], 0

    def add(t, vals, cycle=None):
        nonlocal n
        n += 1
        if n <= a.max:
            row = {"t": t, "t_ns": t_ns(t, h), "values": {nm: fmt(vals.get(h.signals[nm][0]), h.signals[nm][1]) for nm in names}}
            if cycle is not None:
                row["cycle"] = cycle
            hits.append(row)

    if a.clock:
        clk = resolve(h, a.clock)
        for cycle, (t, vals) in enumerate(edge_samples(h, rest, codes, h.signals[clk][0], a.edge, lo, hi)):
            if true_at(vals):
                add(t, vals, cycle)
        mode = {"clock": clk, "edge": a.edge}
    else:
        cur, prev_t, pending = {}, None, False
        for t, code, v in body_events(rest, codes):
            if prev_t is not None and t != prev_t and pending:
                if (lo is None or prev_t >= lo) and (hi is None or prev_t <= hi) and true_at(cur):
                    add(prev_t, cur)
                pending = False
            if hi is not None and t > hi:
                break
            prev_t = t
            if code is not None:
                cur[code] = v
                pending = True
        if pending and prev_t is not None and (lo is None or prev_t >= lo) and (hi is None or prev_t <= hi) and true_at(cur):
            add(prev_t, cur)
        mode = {"clock": None, "evaluated": "à chaque instant où un signal de l'expression change"}
    return {"expr": a.expr, **mode, "count": n, "truncated": n > a.max, "hits": hits}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("file")
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("info")
    p = sub.add_parser("signals")
    p.add_argument("--grep")
    p = sub.add_parser("value")
    p.add_argument("signals", nargs="+")
    p.add_argument("--at", required=True)
    for name in ("changes", "sample"):
        p = sub.add_parser(name)
        p.add_argument("signals", nargs="+")
        p.add_argument("--from", dest="from_")
        p.add_argument("--to")
        if name == "sample":
            p.add_argument("--clock", required=True)
            p.add_argument("--edge", choices=("rise", "fall"), default="rise")
    p = sub.add_parser("when")
    p.add_argument("expr")
    p.add_argument("--clock")
    p.add_argument("--edge", choices=("rise", "fall"), default="rise")
    p.add_argument("--from", dest="from_")
    p.add_argument("--to")
    for sp in sub.choices.values():
        sp.add_argument("--max", type=int, default=200)
    for name in ("sample", "when"):
        sub.choices[name].add_argument("--compact", action="store_true")
    a = ap.parse_args()
    try:
        result = {"info": cmd_info, "signals": cmd_signals, "value": cmd_value, "changes": cmd_changes,
                  "sample": cmd_sample, "when": cmd_when}[a.cmd](a)
        if getattr(a, "compact", False):
            result = compact(result)
        rc, payload = 0, {"status": "ok", **result}
    except QueryError as e:
        rc, payload = 1, {"status": "error", "error": str(e)}
    except (OSError, ValueError) as e:
        rc, payload = 2, {"status": "error", "error": str(e)}
    print(dump({"schema": "sf-tools/wave/1", "file": a.file, "command": a.cmd, **payload}))
    return rc


if __name__ == "__main__":
    sys.exit(main())
