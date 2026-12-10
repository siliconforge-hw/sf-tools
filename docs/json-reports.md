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
