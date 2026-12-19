#!/usr/bin/env bash
# Implémentation hors contexte (OOC) du top de l'IP dans le FPGA visé : synthèse, placement, routage,
# timing et ressources à la fréquence cible (phase 5, rapport IMP-FPGA). Vivado en mode batch.
# Usage : fpga_ooc.sh [--set JEU] [--period NS] [--part PART]          (depuis la racine du projet)
#   --set JEU     jeu de paramètres de PARAM_SETS (défaut : default)
#   --period NS   période d'horloge visée (défaut : FPGA_CLK_PERIOD_NS de sf-project.env)
#   --part PART   composant (défaut : FPGA_PART de sf-project.env, sinon xc7z020clg400-1, Arty Z7-20)
# Contraintes propres à l'IP (entrées asynchrones, ASYNC_REG…) : synth/fpga/ooc.xdc, s'il existe ; l'horloge
# de chaque port clk_i / clk_<dom>_i est créée par le flow.
# Sorties : build/fpga/ooc/<jeu>/ (rapports Vivado, routed.dcp, vivado.log) et fpga.json (docs/json-reports.md).
# Code de sortie : 0 timing respecté (setup et hold), 1 sinon ou en cas d'erreur.
set -uo pipefail

SF_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$SF_ROOT/bin/sf_env.sh"   # VIVADO, VITIS_SETTINGS
SET=default; PERIOD=""; PART=""
while [ $# -gt 0 ]; do
	case "$1" in
		--set) SET="$2"; shift 2 ;;
		--period) PERIOD="$2"; shift 2 ;;
		--part) PART="$2"; shift 2 ;;
		-h|--help) sed -n '2,12p' "$0"; exit 0 ;;
		*) echo "fpga_ooc.sh : option inconnue $1"; exit 1 ;;
	esac
done

[ -f sf-project.env ] || { echo "fpga_ooc.sh : sf-project.env absent (lancer depuis la racine du projet)"; exit 1; }
env_get() { sed -n "s/^$1=\([^ #]*\).*/\1/p" sf-project.env | tail -1; }
TOP="$(env_get TOP_MODULE)"
PERIOD="${PERIOD:-$(env_get FPGA_CLK_PERIOD_NS)}"
PART="${PART:-$(env_get FPGA_PART)}"; PART="${PART:-xc7z020clg400-1}"
[ -n "$TOP" ] || { echo "fpga_ooc.sh : TOP_MODULE absent de sf-project.env"; exit 1; }
[[ "$PERIOD" =~ ^[0-9]+(\.[0-9]+)?$ ]] || {
	echo "fpga_ooc.sh : période cible inconnue : FPGA_CLK_PERIOD_NS=<ns> dans sf-project.env (valeur de la TS), ou --period"; exit 1; }

# Paramètres du jeu demandé (même source que make lint-all et le banc cocotb)
PARAMS="$(python3 -I "$SF_ROOT/sim/sf_params.py" . | awk -F'\t' -v s="$SET" '$1 == s {print $2; f=1} END {exit !f}')" \
	|| { echo "fpga_ooc.sh : jeu de paramètres « $SET » absent de PARAM_SETS"; exit 1; }

PROJ="$PWD"
OUT="build/fpga/ooc/$SET"
rm -rf "$OUT"; mkdir -p "$OUT"
OUT_ABS="$(cd "$OUT" && pwd)"
# Sources : paquets d'abord (types utilisés par les autres fichiers), code généré compris
{ find src -name '*_pkg.sv' | sort; find src \( -name '*.sv' -o -name '*.v' \) ! -name '*_pkg.sv' | sort; } \
	| sed "s|^|$PWD/|" >"$OUT/sources.txt"
XDC="-"; [ -f synth/fpga/ooc.xdc ] && XDC="$PWD/synth/fpga/ooc.xdc"

echo "== Vivado OOC : $TOP, $PART, $PERIOD ns, jeu $SET ${PARAMS:+($PARAMS)}"
[ -f "$VITIS_SETTINGS" ] || { echo "fpga_ooc.sh : $VITIS_SETTINGS introuvable (VITIS_SETTINGS, bin/sf_config.sh)"; exit 1; }
START=$(date +%s)
# settings64.sh lit des variables non définies : set +u le temps de le charger
( cd "$OUT" && set +u && source "$VITIS_SETTINGS" >/dev/null 2>&1 && set -u && "$VIVADO" -mode batch -nojournal -log vivado.log \
	-source "$SF_ROOT/fpga/ooc.tcl" -tclargs "$PROJ" "$TOP" "$PART" "$PERIOD" "$OUT_ABS" "$OUT_ABS/sources.txt" "$XDC" $PARAMS \
	>"$OUT_ABS/vivado.stdout" 2>&1 )
RC=$?
[ -f "$OUT/vivado.log" ] || { echo "fpga_ooc.sh : Vivado n'a pas démarré (sortie : $OUT/vivado.stdout)"; tail -5 "$OUT/vivado.stdout"; }
python3 -I "$SF_ROOT/bin/fpga_report.py" --dir "$OUT" --set "$SET" --params "$PARAMS" --vivado-rc "$RC" \
	--duration "$(( $(date +%s) - START ))"
