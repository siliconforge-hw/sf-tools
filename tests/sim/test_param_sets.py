"""Test sf-tools : lecture des jeux de paramètres (sim/sf_params.py), telle que le banc cocotb l'utilise
par sf_cocotb.load_param_sets. Python seul (pas de simulateur)."""

import sys
from pathlib import Path

import pytest

SF_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(SF_ROOT / "sim"))
from sf_cocotb import ParamSetsError, load_param_sets  # noqa: E402


def project(tmp_path, env_line, conf=None):
    (tmp_path / "sf-project.env").write_text("PROJECT=t\nTOP_MODULE=t_top\n" + env_line)
    if conf is not None:
        (tmp_path / "sim").mkdir()
        (tmp_path / "sim" / "param_sets.conf").write_text(conf)
    return tmp_path


def test_reads_sets_in_order(tmp_path):
    conf = "# commentaire\ndefault\nd1  DEPTH_LOG2=1   # fin de ligne\nw16 DEPTH_LOG2=0x3 WIDTH=16\nbig CLK=50_000_000\n"
    sets = load_param_sets(project(tmp_path, "PARAM_SETS=sim/param_sets.conf\n", conf))
    assert list(sets) == ["default", "d1", "w16", "big"]
    assert sets["default"] == {}
    assert sets["w16"] == {"DEPTH_LOG2": 3, "WIDTH": 16}
    assert sets["big"] == {"CLK": 50_000_000}


def test_without_param_sets(tmp_path):
    assert load_param_sets(project(tmp_path, "")) == {"default": {}}


@pytest.mark.parametrize(
    "conf, message",
    [
        ("d0 DEPTH_LOG2=abc\n", "valeur entière"),
        ("d0 DEPTH_LOG2\n", "PARAM=valeur"),
        ("D0\n", "invalide"),
        ("a\na\n", "déjà défini"),
        ("x W=1 W=2\n", "répété"),
        ("# vide\n", "aucun jeu"),
    ],
)
def test_errors(tmp_path, conf, message):
    with pytest.raises(ParamSetsError, match=message):
        load_param_sets(project(tmp_path, "PARAM_SETS=sim/param_sets.conf\n", conf))


def test_missing_file(tmp_path):
    with pytest.raises(ParamSetsError, match="introuvable"):
        load_param_sets(project(tmp_path, "PARAM_SETS=sim/absent.conf\n"))
