#!/usr/bin/env bash
# Lint de toutes les configurations de paramètres du projet (phase 4 RÉGRESSION) : lint.sh une fois par jeu
# du fichier PARAM_SETS de sf-project.env (sim/sf_params.py), avec ses propres journaux (build/lint/<jeu>/).
# La norme SF-HDL-001, indépendante des paramètres, n'est contrôlée qu'une fois (premier jeu).
# Sans PARAM_SETS : un seul passage, identique à lint.sh.
# Usage : lint_all.sh -t top [options de lint.sh, sauf -P]... fichier_ou_dossier...   (depuis la racine du projet)
# Code de sortie : 0 si tous les jeux passent, 1 sinon.
set -uo pipefail

SF_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ARGS=("$@")
for a in "${ARGS[@]+"${ARGS[@]}"}"; do
	[ "$a" != -P ] || { echo "lint_all.sh : -P interdit, les paramètres viennent de PARAM_SETS (sf-project.env)"; exit 1; }
done

SETS="$(python3 -I "$SF_ROOT/sim/sf_params.py" .)" || exit 1
LOG_ROOT="${LINT_LOG_DIR:-build/lint}"
FAIL=0; FIRST=1; RESULTS=()
while IFS=$'\t' read -r name params; do
	P_ARGS=(); for p in $params; do P_ARGS+=(-P "$p"); done
	STYLE_ARG=(); [ $FIRST -eq 1 ] || STYLE_ARG=(--no-style)
	echo "################ jeu de paramètres : $name ${params:+($params)}"
	LINT_LOG_DIR="$LOG_ROOT/$name" bash "$SF_ROOT/bin/lint.sh" "${ARGS[@]}" "${P_ARGS[@]+"${P_ARGS[@]}"}" "${STYLE_ARG[@]+"${STYLE_ARG[@]}"}"
	if [ $? -eq 0 ]; then RESULTS+=("   OK     $name"); else RESULTS+=("   ÉCHEC  $name  (journaux : $LOG_ROOT/$name/)"); FAIL=1; fi
	FIRST=0
done <<<"$SETS"

echo
echo "== Lint par jeu de paramètres"
printf '%s\n' "${RESULTS[@]}"
[ $FAIL -eq 0 ] && echo "LINT-ALL : OK (${#RESULTS[@]} jeu(x))" || echo "LINT-ALL : ÉCHEC"
exit $FAIL
