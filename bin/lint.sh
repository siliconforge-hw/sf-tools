#!/usr/bin/env bash
# Lint RTL en quatre passes : Verilator -Wall, Icarus (-g2012), Yosys (synthèse générique + détection de latch),
# norme SF-HDL-001 (si sf-project.env du projet la déclare — HDL_STANDARD —, ou --style).
# Usage : lint.sh [-t top] [-D MACRO=val]... [-I dir]... [-P PARAM=val]... [--style|--no-style] [--ip prefixe]
#                fichier_ou_dossier...
#   -P : valeur d'un paramètre du top (entier), passée aux trois outils (Verilator -G, slang -G, Icarus -P) ;
#        exige -t. Jeux de paramètres du projet : lint_all.sh (make lint-all).
# À lancer depuis la racine du projet.
# Code de sortie : 0 si aucune erreur, 1 sinon. Les warnings n'échouent pas le lint mais sont listés.
# Rapport JSON : $LINT_LOG_DIR/lint.json (défaut build/lint/lint.json), format : docs/json-reports.md.
set -u
source "$(dirname "$0")/sf_env.sh"   # VERILATOR, IVERILOG, YOSYS (config/defaults.env, ~/.config/sf-tools/config.env)

TOP=""
DEFS=()
PARAMS=()
INCS=()
FILES=()
STYLE=auto
IP=""

while [ $# -gt 0 ]; do
	case "$1" in
		-t) TOP="$2"; shift 2 ;;
		-D) DEFS+=("$2"); shift 2 ;;
		-I) INCS+=("$2"); shift 2 ;;
		-P) PARAMS+=("$2"); shift 2 ;;
		--style) STYLE=force; shift ;;
		--no-style) STYLE=off; shift ;;
		--ip) IP="$2"; shift 2 ;;
		-h|--help) sed -n '2,9p' "$0"; exit 0 ;;
		*)
			if [ -d "$1" ]; then
				while IFS= read -r f; do FILES+=("$f"); done < <(find "$1" -type f \( -name '*.v' -o -name '*.sv' \) | sort)
			else
				FILES+=("$1")
			fi
			shift ;;
	esac
done

[ ${#FILES[@]} -gt 0 ] || { echo "lint.sh : aucun fichier RTL"; exit 1; }
for p in "${PARAMS[@]+"${PARAMS[@]}"}"; do
	[[ "$p" =~ ^[A-Za-z_][A-Za-z0-9_]*=-?[0-9]+$ ]] || { echo "lint.sh : -P $p : forme PARAM=entier (décimal)"; exit 1; }
done
[ ${#PARAMS[@]} -eq 0 ] || [ -n "$TOP" ] || { echo "lint.sh : -P exige -t <top>"; exit 1; }

LOG_DIR="${LINT_LOG_DIR:-build/lint}"
mkdir -p "$LOG_DIR"
rm -f "$LOG_DIR"/{verilator,iverilog,yosys,style}.log "$LOG_DIR"/{style,lint}.json
FAIL=0
# statut de chaque passe pour le rapport JSON : ok | fail | na (non applicable) | skipped
V_ST=skipped; I_ST=skipped; Y_ST=skipped; S_ST=skipped

V_ARGS=(); I_ARGS=(); Y_DEFS=""
for d in "${DEFS[@]+"${DEFS[@]}"}"; do V_ARGS+=("+define+$d"); I_ARGS+=("-D$d"); Y_DEFS+=" -D$d"; done
for i in "${INCS[@]+"${INCS[@]}"}"; do V_ARGS+=("-I$i"); I_ARGS+=("-I$i"); Y_DEFS+=" -I$i"; done
# paramètres du top : Verilator -G, Icarus -P<top>.<nom>, slang -G (read_verilog : chparam après lecture)
Y_PARAMS=""; Y_CHPARAM=""
for p in "${PARAMS[@]+"${PARAMS[@]}"}"; do
	V_ARGS+=("-G$p"); I_ARGS+=("-P$TOP.$p"); Y_PARAMS+=" -G $p"; Y_CHPARAM+="chparam -set ${p%%=*} ${p#*=} $TOP; "
done

# Code généré (dossiers gen/, SF-HDL-001 HDL-1.6) : compilé avec le reste, mais ses warnings
# Verilator sont neutralisés (on ne corrige pas un fichier généré) et la norme ne s'y applique pas.
# `lint_off` sans -rule ne couvre que la catégorie lint de Verilator : MULTIDRIVEN est ajouté à part
# (faux positif de PeakRDL-regblock : struct non packé field_storage / field_combo écrit par plusieurs
# processus, visible dès qu'un top instancie le regblock). Limité à */gen/* : un MULTIDRIVEN dans le RTL
# écrit à la main reste bloquant, et Yosys contrôle toujours les pilotes multiples du code généré.
GEN_FILES=()
for f in "${FILES[@]}"; do [[ "/$f" == */gen/* ]] && GEN_FILES+=("$f"); done
V_GEN=()
if [ ${#GEN_FILES[@]} -gt 0 ]; then
	printf '`verilator_config\nlint_off -file "*/gen/*"\nlint_off -rule MULTIDRIVEN -file "*/gen/*"\n' >"$LOG_DIR/gen_waivers.vlt"
	V_GEN=("$LOG_DIR/gen_waivers.vlt")
	echo "   (${#GEN_FILES[@]} fichier(s) généré(s) : warnings Verilator neutralisés, norme non appliquée)"
fi

echo "== [1/4] Verilator --lint-only -Wall"
if command -v "$VERILATOR" >/dev/null; then
	"$VERILATOR" --lint-only -Wall ${TOP:+--top-module "$TOP"} "${V_ARGS[@]+"${V_ARGS[@]}"}" "${V_GEN[@]+"${V_GEN[@]}"}" "${FILES[@]}" >"$LOG_DIR/verilator.log" 2>&1
	rc=$?
	grep -E '^%(Error|Warning)' "$LOG_DIR/verilator.log" | grep -v 'Exiting due to' | head -40
	nerr=$(grep '^%Error' "$LOG_DIR/verilator.log" | grep -vc 'Exiting due to')
	nwarn=$(grep -c '^%Warning' "$LOG_DIR/verilator.log")
	echo "   -> $nerr erreur(s), $nwarn warning(s)  (log : $LOG_DIR/verilator.log)"
	# -Wall rend les warnings fatals : on n'échoue que sur les vraies erreurs
	[ "$nerr" -gt 0 ] && FAIL=1
	# warnings bloquants : latch, boucle combinatoire, multi-driver, $error / $fatal d'élaboration du RTL,
	# net implicite (connexion ou cible d'assign mal nommée, SF-HDL-001 HDL-5.7)
	# (Verilator les classe en warnings USERERROR / USERFATAL ; Icarus et Yosys échouent)
	if grep -qE '^%Warning-(LATCH|UNOPTFLAT|MULTIDRIVEN|USERERROR|USERFATAL|IMPLICIT)' "$LOG_DIR/verilator.log"; then
		echo "   -> warning bloquant (LATCH/UNOPTFLAT/MULTIDRIVEN/USERERROR/USERFATAL/IMPLICIT)"
		FAIL=1
	fi
	[ $rc -ne 0 ] && [ "$nerr" -eq 0 ] && [ "$nwarn" -eq 0 ] && FAIL=1
	V_ST=ok; [ $FAIL -eq 0 ] || V_ST=fail     # première passe : FAIL ne vient que d'elle
else
	echo "   verilator absent, passe ignorée"
fi

echo "== [2/4] Icarus iverilog -g2012"
if command -v "$IVERILOG" >/dev/null; then
	if "$IVERILOG" -g2012 -Wall ${TOP:+-s "$TOP"} "${I_ARGS[@]+"${I_ARGS[@]}"}" -o /dev/null "${FILES[@]}" >"$LOG_DIR/iverilog.log" 2>&1; then
		echo "   -> OK"; I_ST=ok
	elif [ ${#GEN_FILES[@]} -gt 0 ] && ! grep -E '^[^:]+:[0-9]+:' "$LOG_DIR/iverilog.log" | grep -qv '/gen/'; then
		# tous les messages viennent du code généré (PeakRDL : struct non packés, variables automatic)
		n=$(grep -cE '^[^:]+:[0-9]+:' "$LOG_DIR/iverilog.log")
		echo "   -> non applicable : $n message(s), tous dans le code généré, non supporté par Icarus (log : $LOG_DIR/iverilog.log)"; I_ST=na
	else
		head -20 "$LOG_DIR/iverilog.log"
		echo "   -> ÉCHEC (log : $LOG_DIR/iverilog.log)"
		FAIL=1; I_ST=fail
	fi
	grep -i 'warning' "$LOG_DIR/iverilog.log" | head -10
else
	echo "   iverilog absent, passe ignorée"
fi

# Yosys récent + frontend slang (OSS CAD Suite) si disponible, sinon Yosys apt avec read_verilog -sv
# YOSYS de la configuration s'il existe, sinon celui du PATH ; slang utilisé s'il se charge
command -v "$YOSYS" >/dev/null 2>&1 || YOSYS="$(command -v yosys || true)"
SLANG=0
[ -n "$YOSYS" ] && "$YOSYS" -m slang -p "help read_slang" >/dev/null 2>&1 && SLANG=1
echo "== [3/4] Yosys synth générique ($("$YOSYS" -V 2>/dev/null | awk '{print $2}')$([ $SLANG -eq 1 ] && echo " + slang"))"
if [ -n "$YOSYS" ]; then
	if [ $SLANG -eq 1 ]; then
		Y_ARGS=(-m slang)
		READ="read_slang$Y_DEFS$Y_PARAMS ${TOP:+--top $TOP} ${FILES[*]}"
	else
		Y_ARGS=()
		READ="read_verilog -sv$Y_DEFS ${FILES[*]}${Y_CHPARAM:+; ${Y_CHPARAM%; }}"
	fi
	SYN="synth ${TOP:+-top $TOP}"
	[ -z "$TOP" ] && SYN="synth -auto-top"
	Y_ST=ok
	if "$YOSYS" "${Y_ARGS[@]+"${Y_ARGS[@]}"}" -p "$READ; $SYN; check; stat" >"$LOG_DIR/yosys.log" 2>&1; then
		# read_verilog signale « Latch inferred » ; read_slang produit une boucle combinatoire
		latches=$(grep -cE 'Latch inferred|found logic loop' "$LOG_DIR/yosys.log")
		# signal piloté par plusieurs processus (ex. fonction statique appelée de deux blocs, SF-HDL-001 HDL-7.1)
		drivers=$(grep -c 'multiple conflicting drivers' "$LOG_DIR/yosys.log")
		cells=$(grep -m1 -E 'Number of cells|^ +[0-9]+ cells$' "$LOG_DIR/yosys.log" | grep -oE '[0-9]+' | tail -1)
		echo "   -> OK, ${cells:-?} cellules, $latches latch(s)/boucle(s) combinatoire(s)  (log : $LOG_DIR/yosys.log)"
		if [ "$latches" -gt 0 ]; then
			grep -E -A3 'Latch inferred|found logic loop' "$LOG_DIR/yosys.log" | head -12
			FAIL=1; Y_ST=fail
		fi
		if [ "$drivers" -gt 0 ]; then
			echo "   -> pilotes multiples sur $drivers bit(s) (fonction non automatic ? signal affecté dans deux blocs ?)"
			grep -A1 'multiple conflicting drivers' "$LOG_DIR/yosys.log" | head -8
			FAIL=1; Y_ST=fail
		fi
		grep -E '^Warning' "$LOG_DIR/yosys.log" | grep -v 'multiple conflicting drivers' | sort -u | head -10
	else
		grep -E 'ERROR' "$LOG_DIR/yosys.log" | head -10
		echo "   -> ÉCHEC (log : $LOG_DIR/yosys.log)"
		grep -q 'Latch inferred' "$LOG_DIR/yosys.log" \
			|| echo "   (si Verilator passe : construction SV hors du profil SV-synth, ou Yosys apt 0.33 utilisé à la place de slang)"
		FAIL=1; Y_ST=fail
	fi
else
	echo "   yosys absent, passe ignorée"
fi

echo "== [4/4] Norme SF-HDL-001"
SV_FILES=()
for f in "${FILES[@]}"; do [[ "$f" == *.sv ]] && SV_FILES+=("$f"); done
if [ "$STYLE" = off ]; then
	echo "   passe désactivée (--no-style)"
elif [ ${#SV_FILES[@]} -eq 0 ]; then
	echo "   aucun fichier .sv, passe ignorée"
else
	S_ARGS=(--project .)
	[ "$STYLE" = force ] && S_ARGS+=(--force)
	[ -n "$IP" ] && S_ARGS+=(--ip "$IP")
	S_ST=ok
	python3 "$(dirname "$0")/check_style.py" "${S_ARGS[@]}" --json "$LOG_DIR/style.json" "${SV_FILES[@]}" >"$LOG_DIR/style.log" 2>&1 \
		|| { FAIL=1; S_ST=fail; }
	grep '^%Style' "$LOG_DIR/style.log" | head -40
	grep -v '^%Style' "$LOG_DIR/style.log"
	n=$(grep -c '^%Style' "$LOG_DIR/style.log")
	[ "$n" -gt 40 ] && echo "   ($n écarts, liste complète : $LOG_DIR/style.log)"
fi

# --- rapport JSON (docs/json-reports.md) ---
P_JSON=(); for p in "${PARAMS[@]+"${PARAMS[@]}"}"; do P_JSON+=(--param "$p"); done
python3 "$(dirname "$0")/lint_report.py" --log-dir "$LOG_DIR" --top "$TOP" --fail "$FAIL" \
	--status "verilator=$V_ST" --status "iverilog=$I_ST" --status "yosys=$Y_ST" --status "style=$S_ST" \
	"${P_JSON[@]+"${P_JSON[@]}"}" --out "$LOG_DIR/lint.json" || echo "   (rapport JSON non écrit : voir ci-dessus)"

echo
[ $FAIL -eq 0 ] && echo "LINT : OK" || echo "LINT : ÉCHEC"
echo "   rapport : $LOG_DIR/lint.json"
exit $FAIL
