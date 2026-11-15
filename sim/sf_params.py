"""Jeux de paramètres d'un projet sf-tools : source unique pour le lint (lint_all.sh) et le banc cocotb.

Fichier déclaré dans sf-project.env (PARAM_SETS=sim/param_sets.conf), une ligne par jeu :

    # nom   PARAM=valeur ...          (valeurs entières : décimal, 0x…, séparateurs _ admis)
    default
    d0      TX_FIFO_DEPTH_LOG2=0 RX_FIFO_DEPTH_LOG2=0
    s3      SYNC_STAGES=3 CLK_FREQ_HZ=50_000_000

Un jeu ne donne que les paramètres qui diffèrent des valeurs par défaut du top ; « default » sans
paramètre lint et simule le top tel quel. Les noms de jeux sont uniques ([a-z0-9_]+).

Sans dépendance (bibliothèque standard seule) : importé par sf_cocotb, et appelé en ligne de commande
par bin/lint_all.sh :
    python3 -I sf_params.py <projet>      → une ligne par jeu : « nom<TAB>PARAM=valeur ... » (décimal)
"""

import re
import sys
from pathlib import Path

_NAME = re.compile(r"^[a-z0-9_]+$")
_PARAM = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")


class ParamSetsError(ValueError):
    """Fichier de jeux de paramètres incorrect (message avec fichier et ligne)."""


def param_sets_file(proj):
    """Chemin déclaré par PARAM_SETS dans <proj>/sf-project.env, ou None s'il n'y en a pas."""
    proj = Path(proj)
    env = proj / "sf-project.env"
    if not env.exists():
        return None
    for line in env.read_text().splitlines():
        m = re.match(r"^\s*PARAM_SETS\s*=\s*([^\s#]*)", line)
        if m and m.group(1):
            return proj / m.group(1)
    return None


def parse_param_sets(path):
    """{nom: {PARAM: entier}} dans l'ordre du fichier."""
    path = Path(path)
    if not path.exists():
        raise ParamSetsError(f"{path} : fichier introuvable (PARAM_SETS de sf-project.env)")
    sets = {}
    for n, raw in enumerate(path.read_text().splitlines(), 1):
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        name, *assigns = line.split()
        where = f"{path}:{n}"
        if not _NAME.match(name):
            raise ParamSetsError(f"{where} : nom de jeu « {name} » invalide ([a-z0-9_]+)")
        if name in sets:
            raise ParamSetsError(f"{where} : jeu « {name} » déjà défini")
        params = {}
        for a in assigns:
            key, sep, val = a.partition("=")
            if not sep or not _PARAM.match(key):
                raise ParamSetsError(f"{where} : « {a} » n'est pas de la forme PARAM=valeur")
            if key in params:
                raise ParamSetsError(f"{where} : paramètre {key} répété")
            try:
                params[key] = int(val, 0)
            except ValueError:
                raise ParamSetsError(f"{where} : {key}={val} : valeur entière attendue (décimal, 0x…)") from None
        sets[name] = params
    if not sets:
        raise ParamSetsError(f"{path} : aucun jeu de paramètres")
    return sets


def load_param_sets(proj):
    """Jeux de paramètres du projet <proj> ; {"default": {}} si sf-project.env ne déclare pas PARAM_SETS."""
    path = param_sets_file(proj)
    return parse_param_sets(path) if path else {"default": {}}


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage : sf_params.py <projet>")
    try:
        for name, params in load_param_sets(sys.argv[1]).items():
            print(name + "\t" + " ".join(f"{k}={v}" for k, v in params.items()))
    except ParamSetsError as e:
        sys.exit(f"sf_params : {e}")
