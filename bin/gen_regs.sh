#!/usr/bin/env bash
# Génère, depuis une carte SystemRDL, le banc de registres SV, la couche C SF-CS-001, la doc Markdown et l'IP-XACT.
# Usage : gen_regs.sh [--check] [--cpuif axi4-lite-flat] [--addr-width 12] [--version 1.0] regs/<ip>.rdl
#   --check : régénère dans un dossier temporaire et compare aux fichiers du projet (rien n'est écrit)
# À lancer depuis la racine du projet. Le nom de l'addrmap racine doit être <ip>_regs (HDL-2.3).
# Sorties (SF-HDL-001 HDL-1.6, jamais éditées à la main) :
#   src/gen/<ip>_regs.sv, src/gen/<ip>_regs_pkg.sv   PeakRDL regblock
#   sw/gen/<ip>_regs_hw.h                            regmap/gen_c_hw.py + clang-format (style/clang-format, SF-CS-001)
#   docs/gen/<ip>_regs.md                            PeakRDL markdown
#   ipxact/<ip>_regs.xml                             PeakRDL ip-xact
# Rapport JSON : build/regs/<ip>_regs.json (statut generated | ok | stale | error, docs/json-reports.md)
set -euo pipefail

SF_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$SF_ROOT/bin/sf_env.sh"   # PEAKRDL, CLANG_FORMAT
PYTHON="$(dirname "$PEAKRDL")/python"
CHECK=0
CPUIF="axi4-lite-flat"
ADDR_WIDTH=12             # SF-REG-001 REG-1 : fenêtre de 4 Ko décodée en entier
VERSION="1.0"
RDL=""

while [ $# -gt 0 ]; do
	case "$1" in
		--check) CHECK=1; shift ;;
		--cpuif) CPUIF="$2"; shift 2 ;;
		--addr-width) ADDR_WIDTH="$2"; shift 2 ;;
		--version) VERSION="$2"; shift 2 ;;
		-h|--help) sed -n '2,11p' "$0"; exit 0 ;;
		*) RDL="$1"; shift ;;
	esac
done

[ -n "$RDL" ] && [ -f "$RDL" ] || { echo "gen_regs.sh : fichier .rdl attendu"; exit 1; }
[ -x "$PEAKRDL" ] || { echo "gen_regs.sh : PeakRDL introuvable ($PEAKRDL) : renseigner PEAKRDL (bin/sf_config.sh)"; exit 1; }
command -v "$CLANG_FORMAT" >/dev/null || { echo "gen_regs.sh : $CLANG_FORMAT introuvable (requis pour une sortie C déterministe)"; exit 1; }

NAME=$(basename "$RDL" .rdl)_regs
INC="$SF_ROOT/regmap"     # sf_common.rdl (SF-REG-001)
# REG-5 : IP_NUM de la carte vérifié contre IP_ID de sf-project.env
# (PROJECT_ID, ou IP_ID pour les projets antérieurs à sf-tools 0.10 ; contrôle seulement pour un identifiant IPnnn)
if [ -f sf-project.env ]; then
	SF_IP_ID="$(sed -n 's/^PROJECT_ID=\([^ #]*\).*/\1/p' sf-project.env)"
	[ -n "$SF_IP_ID" ] || SF_IP_ID="$(sed -n 's/^IP_ID=\([^ #]*\).*/\1/p' sf-project.env)"
	export SF_IP_ID
fi
OUT="."
[ $CHECK -eq 1 ] && OUT=$(mktemp -d)
# Rapport JSON écrit en sortie, y compris sur erreur (statut error) ; dossier temporaire de --check supprimé
R_STATUS=""; R_STALE=()
finish() {
	local rc=$?
	[ -n "$R_STATUS" ] || R_STATUS=error
	mkdir -p build/regs
	python3 - "build/regs/$NAME.json" "$RDL" "$R_STATUS" "$([ $CHECK -eq 1 ] && echo check || echo generate)" \
		"${SIGS:-}" "${R_STALE[@]+"${R_STALE[@]}"}" <<'PY' || true
import json, sys
out, rdl, status, mode, sigs, *stale = sys.argv[1:]
name = out.rsplit("/", 1)[-1][:-5]
files = [f"src/gen/{name}.sv", f"src/gen/{name}_pkg.sv", f"sw/gen/{name}_hw.h", f"docs/gen/{name}.md", f"ipxact/{name}.xml"]
open(out, "w").write(json.dumps({"schema": "sf-tools/regs/1", "rdl": rdl, "mode": mode, "status": status,
    "files": files, "stale": stale, "signal_resets": sigs.split(), }, ensure_ascii=False, indent=2) + "\n")
PY
	[ $CHECK -eq 1 ] && rm -rf "$OUT"
	return $rc
}
trap finish EXIT
mkdir -p "$OUT/src/gen" "$OUT/sw/gen" "$OUT/docs/gen" "$OUT/ipxact"

# couche C d'abord : elle porte les contrôles (REG-5) — rien n'est écrit si la carte est incohérente
"$PYTHON" -I "$SF_ROOT/regmap/gen_c_hw.py" -I "$INC" --addr-width "$ADDR_WIDTH" "$RDL" >"$OUT/sw/gen/${NAME}_hw.h.raw" || { rm -f "$OUT/sw/gen/${NAME}_hw.h.raw"; exit 1; }
"$CLANG_FORMAT" --style="file:$SF_ROOT/style/clang-format" --assume-filename="$NAME"_hw.h \
	<"$OUT/sw/gen/${NAME}_hw.h.raw" >"$OUT/sw/gen/${NAME}_hw.h"
rm -f "$OUT/sw/gen/${NAME}_hw.h.raw"
"$PEAKRDL" regblock "$RDL" -I "$INC" -o "$OUT/src/gen/" --cpuif "$CPUIF" --addr-width "$ADDR_WIDTH" --default-reset rst_n \
	--module-name "$NAME" --package-name "${NAME}_pkg"
# markdown : via peakrdl_md.py, pour qu'un reset porté par un signal (SF-REG-001 §7) s'écrive « signal `<nom>` »
# et non avec le repr Python du SignalNode (adresse mémoire, différente à chaque exécution) ; l'exporteur
# signale aussi qu'un signal n'est pas documenté comme un registre : avertissement bénin, filtré
# (pipefail : le code de retour reste celui de peakrdl ; le groupe de filtrage renvoie toujours 0)
"$PYTHON" -I "$SF_ROOT/regmap/peakrdl_md.py" markdown "$RDL" -I "$INC" -o "$OUT/docs/gen/$NAME.md" \
	2>&1 | { grep -v 'Unsupported type of node (SignalNode)' || true; } >&2
# ip-xact : un champ à reset par signal est exporté sans valeur de reset (limitation connue, SF-REG-001 §7)
"$PEAKRDL" ip-xact "$RDL" -I "$INC" -o "$OUT/ipxact/$NAME.xml" --vendor siliconforge --library ip --version "$VERSION"
SIGS="$(grep -oE 'signal `[A-Za-z0-9_]+`' "$OUT/docs/gen/$NAME.md" | cut -d'`' -f2 | sort -u | tr '\n' ' ' || true)"
[ -z "$SIGS" ] || echo "   note : IP-XACT sans valeur de reset pour les champs à reset par signal : ${SIGS% }"

FILES=(src/gen/$NAME.sv src/gen/${NAME}_pkg.sv sw/gen/${NAME}_hw.h docs/gen/$NAME.md ipxact/$NAME.xml)
# Garde-fou : aucune sortie ne doit contenir de repr d'objet Python (non déterministe, et faux pour un lecteur)
for f in "${FILES[@]}"; do
	if grep -qE '<[A-Za-z_.]+ [^<>]* at 0x[0-9a-f]+>' "$OUT/$f"; then
		echo "gen_regs.sh : repr d'objet Python dans $f (sortie non déterministe) :" >&2
		grep -nE '<[A-Za-z_.]+ [^<>]* at 0x[0-9a-f]+>' "$OUT/$f" >&2
		exit 1
	fi
done
if [ $CHECK -eq 1 ]; then
	STALE=0
	for f in "${FILES[@]}"; do
		if ! cmp -s "$OUT/$f" "$f"; then
			echo "   périmé : $f"
			STALE=1; R_STALE+=("$f")
		fi
	done
	if [ $STALE -eq 1 ]; then
		echo "REGS : fichiers générés périmés par rapport à $RDL — lancer make regs"
		R_STATUS=stale
		exit 1
	fi
	echo "REGS : à jour ($RDL)"; R_STATUS=ok
else
	printf '   %s\n' "${FILES[@]}"
	echo "REGS : générés depuis $RDL (cpuif $CPUIF, adresse $ADDR_WIDTH bits, IP-XACT siliconforge:ip:$NAME:$VERSION)"
	R_STATUS=generated
fi
