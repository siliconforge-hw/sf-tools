# Rapports JSON de sf-tools

Chaque outil écrit, en plus de son affichage, un rapport JSON à un emplacement fixe sous `build/`. Un outil (CI, script, assistant) lit ce fichier au lieu d'analyser le texte des journaux. Les rapports ne prennent aucune décision : le statut est celui que l'outil a affiché et renvoyé comme code de sortie.

Chaque rapport porte un champ `schema` (`sf-tools/<outil>/<version>`). Une version de schéma ne change que si un champ change de sens ou disparaît ; un champ ajouté ne la change pas.

| Rapport | Écrit par | Emplacement |
|---|---|---|
| `sf-tools/lint/1` | `bin/lint.sh` (`make lint`) | `build/lint/lint.json` (`LINT_LOG_DIR`) |
| `sf-tools/lint-all/1` | `bin/lint_all.sh` (`make lint-all`) | `build/lint/lint_all.json`, plus un `lint.json` par jeu dans `build/lint/<jeu>/` |
| `sf-tools/style/1` | `bin/check_style.py --json FICHIER` | `build/lint/style.json` quand il est lancé par `lint.sh` |
| `sf-tools/regs/1` | `bin/gen_regs.sh` (`make regs`, `make regs-check`) | `build/regs/<ip>_regs.json` |
| `sf-tools/sim/1` | `bin/sim_report.py` (`make sim-report`) | `build/cocotb/sim_report.json` |
| `sf-tools/fpga/1` | `bin/fpga_ooc.sh` (`make fpga-ooc`) | `build/fpga/ooc/<jeu>/fpga.json` |
| `sf-tools/wave/1` | `bin/wave_query.py` (requête sur une trace `.vcd` / `.fst`) | sortie standard |

La CI des projets (`templates/ci.yml`) les publie à chaque exécution dans l'artefact `reports`.

## `sf-tools/lint/1`

```json
{
  "schema": "sf-tools/lint/1",
  "sf_tools": "0.15.0",
  "top": "uart_top",
  "params": {"TX_FIFO_DEPTH_LOG2": 0},
  "status": "fail",
  "passes": {
    "verilator": {"status": "fail", "log": "build/lint/verilator.log"},
    "iverilog":  {"status": "na",   "log": "build/lint/iverilog.log"},
    "yosys":     {"status": "ok",   "log": "build/lint/yosys.log"},
    "style":     {"status": "ok",   "log": "build/lint/style.log"}
  },
  "cells": 2556,
  "summary": {"errors": 0, "ignored": 21, "warnings": 1, "style": 0, "blocking": 1},
  "issues": [
    {"tool": "verilator", "severity": "warning", "rule": "MULTIDRIVEN", "file": "src/x.sv", "line": 36,
     "column": 4, "message": "Variable written to in always_ff also written by other process…", "blocking": true}
  ]
}
```

- `status` : `ok` ou `fail`, comme le code de sortie de `lint.sh`.
- `passes.*.status` : `ok`, `fail`, `na` (non applicable : code généré PeakRDL qu'Icarus ne compile pas), `skipped` (outil absent, `--no-style`, ou norme non déclarée par le projet).
- `cells` : nombre de cellules de la synthèse générique Yosys (`null` si elle a échoué).
- `issues[]` :
  - `tool` : `verilator`, `iverilog`, `yosys` ou `style` ;
  - `severity` : `error`, `warning`, `style` (écart à SF-HDL-001) ou `ignored` (message d'une passe non applicable) ;
  - `rule` : catégorie Verilator (`MULTIDRIVEN`…), règle de la norme (`HDL-7.9`…), `LATCH`, `LOGIC_LOOP` ou `MULTIDRIVEN` pour Yosys, sinon `null` ;
  - `file`, `line`, `column` : `null` quand l'outil ne les donne pas (pilotes multiples de Yosys : un écart par signal, avec ses bits) ;
  - `blocking` : `true` si l'écart fait à lui seul échouer le lint (erreur, warning bloquant `LATCH` / `UNOPTFLAT` / `MULTIDRIVEN` / `USERERROR` / `USERFATAL`, latch ou pilotes multiples Yosys, écart de norme).

## `sf-tools/lint-all/1`

```json
{"schema": "sf-tools/lint-all/1", "status": "fail",
 "sets": [{"name": "default", "status": "ok", "report": {…sf-tools/lint/1…}},
          {"name": "d0", "status": "fail", "report": {…}}]}
```

Un élément par jeu de paramètres de `PARAM_SETS`, dans l'ordre du fichier, avec le rapport complet du jeu (`report` vaut `null` si `lint.sh` n'a pas pu l'écrire).

## `sf-tools/style/1`

```json
{"schema": "sf-tools/style/1", "standard": "SF-HDL-001", "checked": true, "files": 6,
 "issues": [{"rule": "HDL-7.9", "file": "src/uart_tx.sv", "line": 120, "message": "if sans else dans un always_comb"}]}
```

`checked` vaut `false` quand le projet ne déclare pas la norme (contrôle ignoré).

## `sf-tools/regs/1`

```json
{"schema": "sf-tools/regs/1", "rdl": "regs/uart.rdl", "mode": "check", "status": "stale",
 "files": ["src/gen/uart_regs.sv", "…"], "stale": ["docs/gen/uart_regs.md"], "signal_resets": ["baud_div_reset"]}
```

- `mode` : `generate` (`make regs`) ou `check` (`make regs-check`).
- `status` : `generated`, `ok` (à jour), `stale` (fichiers périmés, listés dans `stale`) ou `error` (carte invalide, contrôle REG-5, outil absent : le détail est dans la sortie de `gen_regs.sh`).
- `signal_resets` : champs dont la valeur de reset vient d'un signal (SF-REG-001 §7), sans valeur de reset dans l'IP-XACT.

## `sf-tools/sim/1`

```json
{"schema": "sf-tools/sim/1", "sf_tools": "0.15.0", "status": "ok",
 "summary": {"tests": 272, "pass": 188, "fail": 0, "skip": 84},
 "runs": [{"run": "verilator_d0", "results": "build/cocotb/verilator_d0/results.xml",
           "tests": 68, "pass": 47, "fail": 0, "skip": 21,
           "testcases": [{"module": "tc_regs", "name": "tc_001_reset_ports", "status": "pass", "time_s": 0.012,
                          "sim_time": 230.0, "sim_time_unit": "ns", "seed": 1795208612, "message": null}]}],
 "failures": []}
```

- `runs[]` : un élément par fichier de résultats cocotb (`results.xml`) trouvé sous `build/cocotb/`, nommé d'après son dossier (simulateur et configuration selon le runner du projet).
- `status` : `ok`, `fail` (au moins un test en échec) ou `empty` (aucun résultat).
- `seed` : graine aléatoire de cocotb, pour rejouer un test à l'identique.
- `failures[]` : les tests en échec de toutes les exécutions, avec leur message (tronqué à 2 000 caractères).
- `sim_report.py` lit les résultats déjà écrits : `make sim-report` fonctionne aussi après une simulation en échec.

## `sf-tools/fpga/1`

Implémentation hors contexte du top dans le FPGA visé (Vivado : synthèse `-mode out_of_context`, placement, routage), à la période de `FPGA_CLK_PERIOD_NS` (ou `--period`), pour un jeu de `PARAM_SETS` (`FPGA_SET`, défaut `default`).

```json
{"schema": "sf-tools/fpga/1", "flow": "ooc", "status": "ok", "top": "uart_top", "part": "xc7z020clg400-1",
 "param_set": "default", "params": {}, "period_ns": 10.0, "clocks": 1, "xdc": null,
 "timing": {"wns_ns": 0.531, "tns_ns": 0.0, "failing_endpoints": 0, "whs_ns": 0.017, "hold_failing_endpoints": 0,
            "fmax_mhz_estimate": 105.61,
            "critical_path": {"from": "u_regs/field_storage_reg[BAUD][DIV][value][11]/C", "to": "u_tx_fifo/empty_r_reg/D",
                              "logic_levels": 13, "data_delay_ns": 9.325}},
 "check_timing": {"no_input_delay": 57, "no_output_delay": 37},
 "utilization": {"lut": {"used": 392, "available": 53200, "percent": 0.74}, "ff": {"used": 328, "available": 106400, "percent": 0.31}},
 "messages": {"critical_warning": 0, "warning": 78, "error": 0}, "critical_messages": [],
 "duration_s": 92, "reports": {"timing": "build/fpga/ooc/default/timing_summary.rpt"}}
```

- `status` : `ok` (routé, marges de setup `wns_ns` et de hold `whs_ns` positives ou nulles), `fail` (marge négative), `unconstrained` (aucun chemin contraint : pas de port `clk_i` / `clk_<dom>_i`), `error` (synthèse ou Vivado en échec : `error`, `critical_messages`, `reports.log`).
- `fmax_mhz_estimate` : `1000 / (période − WNS)`, une estimation pour un seul domaine d'horloge.
- `check_timing` : contrôles non nuls de `check_timing` (`no_input_delay`, `no_output_delay`, `no_clock`, `unconstrained_internal_endpoints`…). Les délais d'entrée et de sortie, les chemins asynchrones et `ASYNC_REG` se déclarent dans `synth/fpga/ooc.xdc` ; l'horloge est créée par le flow.
- `utilization` : `lut`, `lut_logic`, `lut_memory`, `ff`, `mux_f7`, `mux_f8`, `bram`, `dsp`, `iob`, `bufg` (utilisés, disponibles, pourcentage).

## `sf-tools/wave/1`

Réponse de `bin/wave_query.py FICHIER COMMANDE …` à une question sur une trace (`.vcd`, ou `.fst` converti à la volée par `fst2vcd`). Aide complète : `wave_query.py -h`.

```json
{"schema": "sf-tools/wave/1", "file": "build/cocotb/verilator/dump.vcd", "command": "sample", "status": "ok",
 "clock": "uart_tx.clk_i", "edge": "rise", "sampled": "valeur juste avant le front (vue par les bascules)",
 "truncated": false,
 "rows": [{"cycle": 3, "t": 35000, "t_ns": 35.0,
           "values": {"uart_tx.ready_o": {"bin": "1", "int": 1, "hex": "0x1"}}}]}
```

| Commande | Réponse |
|---|---|
| `info` | `timescale`, `end` / `end_ns`, `signals` (nombre), `scopes` |
| `signals [--grep REGEX]` | `signals[]` : `name` (chemin complet, plage de bits comprise), `width`, `type` |
| `value SIG… --at T` | `values` : par signal, valeur après les changements de l'instant T |
| `changes SIG… [--from T] [--to T]` | `changes` : par signal, liste `{t, t_ns, bin, int, hex}` |
| `sample SIG… --clock CLK [--edge rise\|fall]` | `rows[]` : `cycle` (numéro du front), `t`, `values` juste avant le front |
| `when EXPR [--clock CLK]` | `hits[]` : instants où l'expression est vraie (à chaque front, sinon à chaque changement), avec les valeurs des signaux de l'expression |

- Valeur : `bin` (chaîne de la trace, `x`/`z` compris, étendue à la largeur), `int` (`null` si un bit vaut `x` ou `z`), `hex`.
- Temps : `t` en unités de la trace (`timescale` d'`info`), `t_ns` en nanosecondes. En entrée, avec unité (`1500ns`, `1.5us`) ou en unités de la trace.
- Signaux : chemin complet, ou fin de nom sans ambiguïté ; les ports que Verilator duplique dans `$rootio` ne créent pas d'ambiguïté (le vrai nom l'emporte).
- `--max N` (défaut 200) borne le nombre de lignes ; `truncated` le signale.
- `--compact` (`sample`, `when`) : `columns` (`cycle` s'il y a une horloge, `t_ns`, puis les signaux) et `rows`, une liste par front, au lieu d'un objet par valeur. Valeur entière, ou chaîne binaire si un bit vaut `x` ou `z`. À préférer dès que la fenêtre dépasse quelques cycles.
- Erreur : `"status": "error"` et `error` (signal inconnu avec des noms proches, signal ambigu avec les candidats, expression refusée) ; code de sortie 1 (requête) ou 2 (fichier).

