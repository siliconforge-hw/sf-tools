#!/usr/bin/env bash
# Tests de non-régression de sf-tools (local et CI). Besoins : venvs PeakRDL et cocotb, clang-format,
# Verilator, Icarus, Yosys + slang (config/defaults.env, ou ci/setup_tools.sh).
set -euo pipefail

SF_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
FAIL=0
ok()   { echo "   OK    $*"; }
fail() { echo "   ÉCHEC $*"; FAIL=1; }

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
# contre-exemple : MULTIDRIVEN dans du RTL écrit à la main → le lint doit échouer
if bash "$SF_ROOT/bin/lint.sh" -t multidriven_bad --style src/multidriven_bad.sv >"$WORK/lint_bad.log" 2>&1; then
	fail "MULTIDRIVEN hors gen/ non détecté"
else
	grep -q 'warning bloquant' "$WORK/lint_bad.log" && grep -q '^%Warning-MULTIDRIVEN' build/lint/verilator.log \
		&& ok "MULTIDRIVEN hors gen/ toujours bloquant" || { cat "$WORK/lint_bad.log"; fail "échec du contre-exemple pour une autre raison"; }
fi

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

echo
[ $FAIL -eq 0 ] && echo "TESTS : tous OK" || { echo "TESTS : échec"; exit 1; }
