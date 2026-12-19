#!/usr/bin/env bash
# Tests de non-régression de sf-tools (local et CI). Besoins : venvs PeakRDL et cocotb, clang-format,
# Verilator, Icarus, Yosys + slang (config/defaults.env, ou ci/setup_tools.sh).
set -euo pipefail

SF_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
FAIL=0
ok()   { echo "   OK    $*"; }
fail() { echo "   ÉCHEC $*"; FAIL=1; }
# jcheck <description> <rapport.json> <expression Python sur r (le rapport chargé)>
jcheck() {
	if python3 -c "import json,sys; r=json.load(open(sys.argv[1])); sys.exit(0 if ($3) else 1)" "$2" 2>/dev/null; then
		ok "JSON : $1"
	else
		fail "JSON : $1 ($2)"
	fi
}

# --- gen_regs.sh : reset par signal (SF-REG-001 §7), sorties déterministes ---
echo "== gen_regs.sh : reset par signal"
mkdir -p "$WORK/p/regs"; cp "$SF_ROOT/tests/regs/sigreset.rdl" "$WORK/p/regs/"
cd "$WORK/p"
bash "$SF_ROOT/bin/gen_regs.sh" regs/sigreset.rdl >"$WORK/gen1.log" 2>&1 || { cat "$WORK/gen1.log"; fail "première génération"; exit 1; }
mkdir -p "$WORK/run1"; cp -r src sw docs ipxact "$WORK/run1/"
bash "$SF_ROOT/bin/gen_regs.sh" regs/sigreset.rdl >"$WORK/gen2.log" 2>&1 || { cat "$WORK/gen2.log"; fail "seconde génération"; exit 1; }
for f in src/gen/sigreset_regs.sv src/gen/sigreset_regs_pkg.sv sw/gen/sigreset_regs_hw.h docs/gen/sigreset_regs.md ipxact/sigreset_regs.xml; do
	cmp -s "$f" "$WORK/run1/$f" && ok "identique sur deux générations : $f" || fail "diffère d'une génération à l'autre : $f"
done
if bash "$SF_ROOT/bin/gen_regs.sh" --check regs/sigreset.rdl >"$WORK/check.log" 2>&1; then ok "--check renvoie 0"; else cat "$WORK/check.log"; fail "--check renvoie 1"; fi
jcheck "registres à jour (status ok, mode check, reset par signal div_reset)" build/regs/sigreset_regs.json \
	'r["schema"] == "sf-tools/regs/1" and r["status"] == "ok" and r["mode"] == "check" and r["signal_resets"] == ["div_reset"]'
echo "<!-- modifié -->" >>docs/gen/sigreset_regs.md
bash "$SF_ROOT/bin/gen_regs.sh" --check regs/sigreset.rdl >/dev/null 2>&1 || true
jcheck "registres périmés (status stale, fichier listé)" build/regs/sigreset_regs.json \
	'r["status"] == "stale" and r["stale"] == ["docs/gen/sigreset_regs.md"]'
bash "$SF_ROOT/bin/gen_regs.sh" regs/sigreset.rdl >/dev/null 2>&1
jcheck "registres régénérés (status generated)" build/regs/sigreset_regs.json 'r["status"] == "generated" and r["mode"] == "generate"'
grep -q 'signal `div_reset`' docs/gen/sigreset_regs.md && ok "markdown : reset « signal \`div_reset\` »" || fail "markdown : reset du champ DIV"
! grep -rqE ' at 0x[0-9a-f]+>' src sw docs ipxact && ok "aucun repr d'objet Python" || fail "repr d'objet Python dans une sortie"
! grep -q 'Unsupported type of node' "$WORK/gen2.log" && ok "pas d'avertissement bénin de l'exporteur markdown" || fail "avertissement SignalNode affiché"
grep -q 'IP-XACT sans valeur de reset .*div_reset' "$WORK/gen2.log" && ok "note de limitation IP-XACT" || fail "note de limitation IP-XACT absente"
awk '/<ipxact:name>DIV</,/<\/ipxact:field>/' ipxact/sigreset_regs.xml | grep -q 'ipxact:reset' \
	&& fail "IP-XACT : valeur de reset écrite pour DIV" || ok "IP-XACT : DIV sans valeur de reset"
grep -q 'hwif_in.div_reset' src/gen/sigreset_regs.sv && ok "regblock : reset de DIV chargé depuis hwif_in.div_reset" || fail "regblock : hwif_in.div_reset absent"
! grep -qE '^#define SIGRESET_DIVR(_DIV)?_RESET ' sw/gen/sigreset_regs_hw.h && ok "couche C : pas de macro RESET pour DIVR ni DIV" || fail "couche C : macro RESET pour un reset par signal"
grep -q 'SIGRESET_DIVR_DIV : reset value from hardware signal div_reset' sw/gen/sigreset_regs_hw.h && ok "couche C : reset de DIV documenté (signal div_reset)" || fail "couche C : commentaire du reset de DIV"

# --- lint.sh : top écrit à la main qui instancie le regblock (code généré de la section précédente) ---
echo "== lint.sh : top + regblock PeakRDL"
mkdir -p "$WORK/p/src"; cp "$SF_ROOT/tests/lint/sigreset_top.sv" "$SF_ROOT/tests/lint/multidriven_bad.sv" "$WORK/p/src/"
cd "$WORK/p"
if bash "$SF_ROOT/bin/lint.sh" -t sigreset_top --style src/gen/sigreset_regs_pkg.sv src/gen/sigreset_regs.sv src/sigreset_top.sv >"$WORK/lint_ok.log" 2>&1; then
	ok "make lint vert (top + regblock)"
else
	grep -E '%|->' "$WORK/lint_ok.log" | head -10; fail "lint en échec sur top + regblock"
fi
[ "$(grep -c '^%Warning' build/lint/verilator.log)" -eq 0 ] && ok "Verilator : 0 warning (code généré neutralisé, MULTIDRIVEN compris)" || fail "Verilator : warnings restants"
grep -q 'lint_off -rule MULTIDRIVEN -file "\*/gen/\*"' build/lint/gen_waivers.vlt && ok "dérogation MULTIDRIVEN limitée à */gen/*" || fail "dérogation MULTIDRIVEN absente ou trop large"
jcheck "lint vert : status ok, Icarus non applicable, 0 bloquant, messages du code généré ignorés, cellules" build/lint/lint.json \
	'r["schema"] == "sf-tools/lint/1" and r["status"] == "ok" and r["passes"]["iverilog"]["status"] == "na" and r["summary"]["blocking"] == 0 and r["summary"]["ignored"] > 0 and r["cells"] > 0 and r["passes"]["style"]["status"] == "ok"'
# contre-exemple : MULTIDRIVEN dans du RTL écrit à la main → le lint doit échouer
if bash "$SF_ROOT/bin/lint.sh" -t multidriven_bad --style src/multidriven_bad.sv >"$WORK/lint_bad.log" 2>&1; then
	fail "MULTIDRIVEN hors gen/ non détecté"
else
	grep -q 'warning bloquant' "$WORK/lint_bad.log" && grep -q '^%Warning-MULTIDRIVEN' build/lint/verilator.log \
		&& ok "MULTIDRIVEN hors gen/ toujours bloquant" || { cat "$WORK/lint_bad.log"; fail "échec du contre-exemple pour une autre raison"; }
fi
jcheck "lint en échec : MULTIDRIVEN Verilator localisé et bloquant, Yosys regroupé par signal" build/lint/lint.json \
	'r["status"] == "fail" and any(i["tool"] == "verilator" and i["rule"] == "MULTIDRIVEN" and i["blocking"] and i["file"].endswith("multidriven_bad.sv") and isinstance(i["line"], int) for i in r["issues"]) and [i["message"] for i in r["issues"] if i["tool"] == "yosys" and i["rule"] == "MULTIDRIVEN"] == ["pilotes multiples sur multidriven_bad.cnt_r [0..3]"]'

# contre-exemple : net implicite (cible d'assign mal nommée) → le lint doit échouer (HDL-5.7)
cp "$SF_ROOT/tests/lint/implicit_bad.sv" "$WORK/p/src/"
if LINT_LOG_DIR=build/lint_implicit bash "$SF_ROOT/bin/lint.sh" -t implicit_bad --style src/implicit_bad.sv >"$WORK/lint_implicit.log" 2>&1; then
	fail "net implicite non détecté"
else
	grep -q '^%Warning-IMPLICIT' build/lint_implicit/verilator.log && ok "net implicite bloquant (IMPLICIT)" || { cat "$WORK/lint_implicit.log"; fail "échec du contre-exemple IMPLICIT pour une autre raison"; }
fi
jcheck "net implicite : écart IMPLICIT bloquant dans le rapport" build/lint_implicit/lint.json \
	'any(i["rule"] == "IMPLICIT" and i["blocking"] for i in r["issues"])'

# --- sim/sf_cocotb.py : axil_bus sur des ports suffixés (HDL-3.4), simulation Verilator ---
echo "== sf_cocotb.axil_bus : simulation (Verilator)"
source "$SF_ROOT/bin/sf_env.sh"   # COCOTB_VENV
PATH="$(dirname "$VERILATOR"):$PATH"
if SF_TEST_SRC="$WORK/p/src" SF_TEST_BUILD="$WORK/build" "$COCOTB_VENV/bin/pytest" -q -s -p no:cacheprovider \
	"$SF_ROOT/tests/sim/test_axil_bus.py" >"$WORK/sim.log" 2>&1; then
	grep -qE 'TESTS=4 PASS=4 FAIL=0' "$WORK/sim.log" && ok "4 tests cocotb PASS (ID, reset par paramètre, écriture relue, préfixe refusé)" \
		|| { tail -20 "$WORK/sim.log"; fail "résumé cocotb inattendu"; }
else
	tail -30 "$WORK/sim.log"; fail "simulation axil_bus"
fi

# --- check_style.py : règles de SF-HDL-001 §7 et §8 (exemple de la norme + un cas par faute) ---
echo "== check_style.py : SF-HDL-001 v1.5"
if "$COCOTB_VENV/bin/pytest" -q -p no:cacheprovider "$SF_ROOT/tests/style/test_style_rules.py" >"$WORK/style.log" 2>&1; then
	ok "règles §7 / §8 : $(grep -oE '[0-9]+ passed' "$WORK/style.log") (exemple de la norme propre, chaque faute signalée)"
else
	tail -30 "$WORK/style.log"; fail "règles §7 / §8"
fi

# --- jeux de paramètres : lecteur Python (sf_params / sf_cocotb) ---
echo "== sf_params : lecture des jeux de paramètres"
if "$COCOTB_VENV/bin/pytest" -q -p no:cacheprovider "$SF_ROOT/tests/sim/test_param_sets.py" >"$WORK/params.log" 2>&1; then
	ok "lecteur : $(grep -oE '[0-9]+ passed' "$WORK/params.log")"
else
	tail -20 "$WORK/params.log"; fail "lecteur des jeux de paramètres"
fi

# --- lint_all.sh : lint de chaque jeu de paramètres (make lint-all) ---
echo "== lint_all.sh : jeux de paramètres"
mkdir -p "$WORK/l/src" "$WORK/l/sim"; cp "$SF_ROOT/tests/params/pdemo_top.sv" "$WORK/l/src/"; cp "$SF_ROOT"/tests/params/param_sets*.conf "$WORK/l/sim/"
cd "$WORK/l"
printf 'PROJECT=pdemo\nTOP_MODULE=pdemo_top\nIP_PREFIX=pdemo\nHDL_STANDARD=SF-HDL-001\nPARAM_SETS=sim/param_sets.conf\n' >sf-project.env
if bash "$SF_ROOT/bin/lint_all.sh" -t pdemo_top src/ >"$WORK/lall_ok.log" 2>&1; then ok "jeux corrects : lint-all vert"; else tail -20 "$WORK/lall_ok.log"; fail "jeux corrects : lint-all en échec"; fi
grep -q 'LINT-ALL : OK (3 jeu(x))' "$WORK/lall_ok.log" && ok "une ligne de résultat par jeu (3)" || fail "résumé par jeu"
# les paramètres atteignent Yosys : nombre de cellules différent selon le jeu
cells=$(grep -oE 'OK, [0-9]+ cellules' "$WORK/lall_ok.log" | grep -oE '[0-9]+' | tr '\n' ' ')
[ "$cells" = "32 16 128 " ] && ok "paramètres transmis à Yosys (cellules par jeu : $cells)" || fail "cellules par jeu inattendues : $cells"
[ "$(grep -c '0 écart(s) SF-HDL-001' "$WORK/lall_ok.log")" -eq 1 ] && ok "norme contrôlée une seule fois" || fail "norme contrôlée plusieurs fois"
sed -i 's|^PARAM_SETS=.*|PARAM_SETS=sim/param_sets_bad.conf|' sf-project.env
if bash "$SF_ROOT/bin/lint_all.sh" -t pdemo_top src/ >"$WORK/lall_bad.log" 2>&1; then
	fail "jeu défectueux d0 non détecté"
else
	grep -q 'ÉCHEC  d0' "$WORK/lall_bad.log" && grep -q '   OK     default' "$WORK/lall_bad.log" && ok "jeu défectueux : seul d0 en échec" || fail "résumé du jeu défectueux"
	grep -q '^%Warning-USERERROR' build/lint/d0/verilator.log && ok "Verilator : \$error d'élaboration bloquant (USERERROR)" || fail "Verilator : USERERROR absent"
	grep -q 'Design elaboration failed' build/lint/d0/yosys.log && ok "Yosys + slang : élaboration refusée pour d0" || fail "Yosys : d0 accepté"
fi
jcheck "lint-all : un rapport par jeu, seul d0 en échec, USERERROR bloquant" build/lint/lint_all.json \
	'r["schema"] == "sf-tools/lint-all/1" and r["status"] == "fail" and [(x["name"], x["status"]) for x in r["sets"]] == [("default", "ok"), ("d0", "fail")] and r["sets"][1]["report"]["params"] == {"DEPTH_LOG2": 0} and any(i["rule"] == "USERERROR" and i["blocking"] for i in r["sets"][1]["report"]["issues"])'

# --- sim_report.py : résumé JSON des résultats cocotb ---
echo "== sim_report.py : résumé des simulations"
if python3 "$SF_ROOT/bin/sim_report.py" --build "$WORK/build/cocotb" --out "$WORK/sim_ok.json" >"$WORK/simrep.log" 2>&1; then
	ok "rapport écrit, code de sortie 0"
else
	cat "$WORK/simrep.log"; fail "sim_report.py en échec sur une simulation verte"
fi
jcheck "simulation verte : 4 PASS, graines relevées" "$WORK/sim_ok.json" \
	'r["schema"] == "sf-tools/sim/1" and r["status"] == "ok" and r["summary"]["pass"] == 4 and r["summary"]["fail"] == 0 and all(isinstance(t["seed"], int) for x in r["runs"] for t in x["testcases"])'
mkdir -p "$WORK/simfail/verilator_d0"
cat >"$WORK/simfail/verilator_d0/results.xml" <<'XML'
<testsuites name="cocotb tests"><testsuite name="tc_x" tests="2"><testcase classname="tc_x" name="tc_ok" time="0.1"><properties><property name="random_seed" value="42" /></properties></testcase><testcase classname="tc_x" name="tc_ko" time="0.2"><properties><property name="random_seed" value="42" /></properties><failure message="AssertionError: reçu 0x41, attendu 0x42" /></testcase></testsuite></testsuites>
XML
python3 "$SF_ROOT/bin/sim_report.py" --build "$WORK/simfail" --out "$WORK/sim_ko.json" >/dev/null 2>&1 && fail "sim_report.py : code 0 malgré un échec" || ok "simulation en échec : code de sortie non nul"
jcheck "simulation en échec : test, configuration, graine et message relevés" "$WORK/sim_ko.json" \
	'r["status"] == "fail" and r["failures"] == [{"run": "verilator_d0", "module": "tc_x", "name": "tc_ko", "seed": 42, "message": "AssertionError: reçu 0x41, attendu 0x42"}]'

# --- wave_query.py : requêtes sur une trace aux valeurs connues, en VCD et en FST ---
echo "== wave_query.py : formes d'onde"
if "$COCOTB_VENV/bin/pytest" -q -p no:cacheprovider "$SF_ROOT/tests/wave/test_wave_query.py" >"$WORK/wave.log" 2>&1; then
	ok "requêtes VCD et FST : $(grep -oE '[0-9]+ passed' "$WORK/wave.log")"
else
	tail -30 "$WORK/wave.log"; fail "wave_query.py"
fi
if SF_TEST_BUILD="$WORK/build" "$COCOTB_VENV/bin/pytest" -q -p no:cacheprovider \
	"$SF_ROOT/tests/sim/test_uart_tx_example.py" >"$WORK/wave_sim.log" 2>&1; then
	ok "exemple de la norme simulé sur Icarus ($(command -v iverilog)) et Verilator ; octet relu dans les deux traces"
else
	grep -E 'Error|error|assert|FAILED' "$WORK/wave_sim.log" | head -15; fail "simulation de l'exemple ou relecture des traces"
fi

# --- Vivado (si installé, donc pas dans la CI) : l'exemple de la norme passe le flow FPGA hors contexte ---
echo "== fpga_ooc.sh : Vivado"
if [ -f "${VITIS_SETTINGS:-}" ]; then
	mkdir -p "$WORK/v/src"; cp "$SF_ROOT/tests/style/good/uart_tx.sv" "$WORK/v/src/"; cd "$WORK/v"
	printf 'PROJECT=uart_tx\nTOP_MODULE=uart_tx\nIP_PREFIX=uart\nHDL_STANDARD=SF-HDL-001\nFPGA_CLK_PERIOD_NS=10.0\n' >sf-project.env
	if bash "$SF_ROOT/bin/fpga_ooc.sh" >"$WORK/ooc.log" 2>&1; then ok "exemple de la norme routé à 100 MHz par Vivado ($(grep -oE 'WNS [^,]+' "$WORK/ooc.log"))"; else tail -5 "$WORK/ooc.log"; fail "flow FPGA hors contexte sur l'exemple de la norme"; fi
	jcheck "rapport FPGA : routé, timing respecté, une horloge, ressources relevées" build/fpga/ooc/default/fpga.json \
		'r["schema"] == "sf-tools/fpga/1" and r["status"] == "ok" and r["clocks"] == 1 and r["utilization"]["lut"]["used"] > 0 and r["timing"]["wns_ns"] >= 0'
else
	echo "   (Vivado absent : passe ignorée)"
fi

echo
[ $FAIL -eq 0 ] && echo "TESTS : tous OK" || { echo "TESTS : échec"; exit 1; }
