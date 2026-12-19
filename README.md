# sf-tools — outils de build siliconforge

Outils, normes et modèles utilisés par les projets d'IP siliconforge : lint RTL, contrôle de la norme de codage, génération des registres (SystemRDL), conformité du C embarqué. Ils sont appelés par les `Makefile` des projets ; aucune dépendance à un assistant ou à un éditeur. (Le plugin Claude Code siliconforge, facultatif, appelle les mêmes scripts.)

## Créer un projet

```bash
git clone git@github.com:siliconforge-hw/sf-tools.git ~/workspace/sf-tools     # une fois
~/workspace/sf-tools/bin/new_project.sh --name ip-timer --id IP003 --regs --dir ~/workspace/projects --commit
# dossier existant (spec déjà écrite) : rien n'est écrasé, --commit ne prend que les fichiers créés
~/workspace/sf-tools/bin/new_project.sh --into ~/workspace/projects/rgb-grayscale-rtl-benchmark --id EXP001 --prefix rgb2gray
```

La **catégorie** du projet vient de la famille de son identifiant (`config/categories.conf` : `IP` IP réutilisable, `SYS` système, `DEM` démonstrateur, `EXP` expérience ; numéros attribués dans le registre de la méthode) ; elle fixe le profil par défaut, l'autorisation d'une carte de registres et des dossiers propres (`python/` pour une EXP). Profils `ip`, `board`, `hls` ; `--asic sky130|gf180|both|none`, `--no-fpga`, `--lang sv|v`, `--regs` (carte SystemRDL générée) ; `--help` pour le reste. Le script crée l'arborescence (modèles de `templates/project/` et `templates/`), épingle sf-tools en sous-module sur son dernier tag, renseigne `sf-project.env`, installe la CI et le hook pre-commit, puis vérifie `lint`, `regs-check`, `sw-lint`, `sim-all`. Profil `soc` (CPU, logiciel) non couvert.

## Intégration dans un projet existant

Chaque projet l'intègre en **sous-module git épinglé sur un tag** :

```bash
git submodule add git@github.com:siliconforge-hw/sf-tools.git tools/sf
git -C tools/sf checkout v0.4.0
git config -f .gitmodules submodule.tools/sf.url ../sf-tools   # URL relative : même organisation que le projet
git add .gitmodules tools/sf

git clone --recursive <projet>                                  # un clone fonctionne seul, outils EDA installés
```

Le projet se déclare dans **`sf-project.env`** (modèle : `templates/sf-project.env`), lu par le `Makefile` et par les outils :

```
PROJECT=ip-uart
PROJECT_ID=IP002
CATEGORY=ip
TOP_MODULE=uart_top
IP_PREFIX=uart
HDL_STANDARD=SF-HDL-001
PARAM_SETS=sim/param_sets.conf      # optionnel : jeux de paramètres du top (make lint-all, banc cocotb)
```

Le **`Makefile`** du projet inclut les cibles génériques de `make/sf.mk` (depuis sf-tools 0.13.0) : monter le sous-module suffit pour profiter des nouvelles cibles. Modèle : `templates/Makefile.ip`.

```make
include sf-project.env
SF_TOOLS ?= tools/sf
include $(SF_TOOLS)/make/sf.mk
# cibles propres au projet ensuite ; répertoires (SRC_DIR, SIM_DIR…) surchargeables avant l'include
```

Un projet créé avant 0.13.0 a une copie complète de l'ancien modèle : elle continue de fonctionner, mais sans les nouvelles cibles. Migrer : remplacer le `Makefile` par `templates/Makefile.ip` (champ `<projet>` à remplir) et y recopier les cibles propres au projet, s'il en a.

**Jeux de paramètres** (phase 4, RÉGRESSION) : `sim/param_sets.conf`, une ligne par jeu (`nom PARAM=entier …`, seulement les paramètres qui diffèrent des valeurs par défaut du top ; format détaillé dans `sim/sf_params.py`). `make lint-all` lint le top avec chaque jeu (Verilator `-G`, Yosys + slang `-G`, Icarus `-P` ; norme une seule fois) et la CI des projets le lance à la place de `make lint` ; le banc cocotb lit la même source par `sf_cocotb.load_param_sets(PROJ)`. Limite : Icarus 12 (apt) n'applique pas les `$error` d'élaboration — Verilator (`USERERROR`, bloquant) et Yosys les refusent.

## Contenu

| Fichier | Rôle | Cible make |
|---|---|---|
| `bin/lint.sh` | lint 4 passes : Verilator `-Wall`, Icarus, Yosys + slang, norme SF-HDL-001 ; `-P PARAM=val` | `make lint` |
| `bin/fpga_ooc.sh`, `fpga/ooc.tcl`, `bin/fpga_report.py` | implémentation Vivado hors contexte du top (timing, ressources) à la période de `FPGA_CLK_PERIOD_NS`, rapport JSON | `make fpga-ooc` |
| `bin/wave_query.py` | questions sur une trace `.vcd` / `.fst`, réponse JSON : signaux, valeur à un instant, transitions, échantillonnage aux fronts, instants où une condition est vraie | `make wave` (GTKWave) |
| `bin/lint_report.py`, `bin/sim_report.py` | rapports JSON du lint et des simulations (format : `docs/json-reports.md`) | `make lint`, `make sim-report` |
| `bin/lint_all.sh` | lint de chaque jeu de paramètres de `PARAM_SETS`, une ligne de résultat par jeu | `make lint-all` |
| `make/sf.mk` | cibles génériques incluses par le `Makefile` des projets | — |
| `bin/check_style.py`, `bin/sv_struct.py` | contrôle de la norme SF-HDL-001 (activé par `HDL_STANDARD` dans `sf-project.env`) ; `sv_struct.py` analyse la structure des process (if/else, case, FSM, sorties registrées) | — |
| `bin/gen_regs.sh` | SystemRDL → banc de registres SV, couche C SF-CS-001, doc, IP-XACT ; `--check` | `make regs`, `make regs-check` |
| `regmap/gen_c_hw.py` | générateur de `<ip>_regs_hw.h` (structure, macros, hooks, accesseurs typés) | — |
| `bin/sw_lint.sh` | conformité SF-CS-001 : SF-090 (hôte, ARM, RISC-V), headers seuls (SF-004), cppcheck MISRA, clang-format | `make sw-lint`, `make sw-format` |
| `bin/check_tools.sh` | versions des outils EDA installés | `make check-env` |
| `bin/sf_config.sh`, `bin/sf_env.sh`, `config/defaults.env` | configuration des chemins d'outils | `make sf-config` |
| `style/clang-format` | mise en forme C (SF-CS-001 §5.9) | — |
| `docs/standards/` | **SF-HDL-001** (RTL SystemVerilog), **SF-CS-001** (C embarqué), **SF-REG-001** (convention des registres) : les normes appliquées par ces outils | — |
| `regmap/sf_common.rdl` | types SystemRDL communs (SF-REG-001) : `sf_id_t`, `sf_version_t` (bloc `0xF0`), champs `sf_event_f` / `sf_level_f` de `IS` ; inclus automatiquement par `gen_regs.sh` | — |
| `bin/new_project.sh` | création d'un projet complet et vérifié | — |
| `sim/sf_params.py` | lecteur des jeux de paramètres (`PARAM_SETS`), commun au lint et au banc cocotb | `make lint-all` |
| `sim/sf_cocotb.py` | aides cocotb : `load_param_sets(PROJ)` ; `axil_bus(dut, "s_axi")`, bus AXI4-Lite sur des ports suffixés selon HDL-3.4 (`s_axi_awvalid_i`…), que `AxiLiteBus.from_prefix` ne trouve pas ; import : `sys.path.insert(0, str(PROJ / "tools" / "sf" / "sim"))` | `make sim` |
| `templates/` | modèles d'un nouveau projet (`project/` : docs, synth FPGA/ASIC, CHANGELOG, .gitignore) : `Makefile.ip`, `sf-project.env`, `module.sv`, `test_top.py` (cocotb), `README.ip.md`, `editorconfig`, `misra_suppressions.txt`, `ci.yml` (GitHub Actions), `module.v` (Verilog-2005) | — |
| `hooks/pre-commit` | hook git : `lint` / `regs-check` / `sw-lint` selon les fichiers indexés | `make hooks` |
| `ci/setup_tools.sh`, `ci/versions.env`, `ci/requirements-*.txt` | installation épinglée de la chaîne d'outils (CI, nouveau poste Ubuntu 24.04) | — |

**Rapports JSON** : chaque outil écrit aussi un rapport sous `build/` (`build/lint/lint.json`, `build/lint/lint_all.json`, `build/regs/<ip>_regs.json`, `build/cocotb/sim_report.json`), lu par la CI, les scripts ou un assistant au lieu des journaux. Format et emplacements : `docs/json-reports.md`.

Les messages des outils citent les règles des normes (`%Style-HDL-3.1`, `SF-033`, `DP-02`…) : leur texte est dans `docs/standards/`. Le texte des règles MISRA C:2012, payant, n'est pas reproduit (numéros seulement).

## Garanties : pre-commit et CI

- **pre-commit** (`make hooks`, une fois par clone) : avant chaque commit, `make lint` si du RTL est indexé, `make regs-check` si un `.rdl` ou un fichier généré l'est, `make sw-lint` pour du C. Passer outre : `git commit --no-verify`.
- **CI** (`templates/ci.yml` → `.github/workflows/ci.yml`) : à chaque push, un clone `--recursive` du projet installe les outils épinglés (`ci/setup_tools.sh`, en cache) puis lance `regs-check`, `lint`, `sw-lint`, `sim-all`. C'est la garantie permanente qu'un projet se construit avec ses seuls outils. Hors CI : Vivado, LibreLane, RISC-V.

## Tests de sf-tools

`tests/run_tests.sh` : tests de non-régression des scripts — `gen_regs.sh` (carte avec reset porté par un signal, sorties déterministes) `lint.sh` (top écrit à la main qui instancie le regblock : lint vert ; contre-exemple `MULTIDRIVEN` hors `gen/` : lint en échec) `sim/sf_cocotb.py` (simulation Verilator de ce top par `axil_bus`), `sim/sf_params.py` (lecture et erreurs de format), `check_style.py` (exemple de la norme sans écart, puis une faute par règle de SF-HDL-001 §7–§8 : chacune signalée) et `lint_all.sh` (trois jeux corrects, paramètres vérifiés jusqu'à Yosys ; un jeu défectueux qui doit échouer). Lancés par la CI de ce dépôt (`.github/workflows/ci.yml`, outils de `ci/setup_tools.sh` en cache) à chaque push sur `main` et à chaque tag.

## Configurer les chemins des outils

Les chemins par défaut sont ceux de l'environnement de référence (`config/defaults.env`). Sur un autre poste :

```bash
bash tools/sf/bin/sf_config.sh --init     # crée ~/.config/sf-tools/config.env, tout commenté
$EDITOR ~/.config/sf-tools/config.env      # décommenter les lignes qui diffèrent (souvent TOOLS_ROOT suffit)
bash tools/sf/bin/sf_config.sh            # vérifier : valeur, origine (env/user/defaults), (absent)
```

Priorité : variable d'environnement (`PEAKRDL=… make regs`) > fichier utilisateur > défauts. Le fichier utilisateur vaut pour tous les projets ; il n'est jamais versionné. Les Makefiles lisent la même configuration (`sf_config.sh --get`).

Outils attendus : Verilator, Icarus, OSS CAD Suite (Yosys + slang), PeakRDL (venv), clang-format, cppcheck (addon MISRA), gcc, arm-none-eabi-gcc, riscv32-unknown-elf-gcc, cocotb (venv), Vivado et LibreLane pour les flots FPGA et ASIC.

## Versionnement

Semver, un tag par version, `CHANGELOG.md`. Un changement qui peut faire échouer le lint d'un projet existant (nouvelle règle contrôlée) est une version MINOR ; un changement de l'interface en ligne de commande des scripts ou des modèles est une version MAJOR. Un tag publié n'est jamais déplacé.
