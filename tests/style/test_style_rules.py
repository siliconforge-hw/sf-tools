"""Test sf-tools : contrôles de SF-HDL-001 v1.5 (bin/check_style.py), §7 et §8.

Chaque cas part de l'exemple correct (tests/style/good/uart_tx.sv, identique à l'exemple de la norme) et y
introduit une seule faute ; le contrôle doit signaler exactement les règles attendues. Python seul.
"""

import re
import sys
from pathlib import Path

import pytest

SF_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(SF_ROOT / "bin"))
import check_style  # noqa: E402

GOOD = SF_ROOT / "tests" / "style" / "good" / "uart_tx.sv"
NORM = next((SF_ROOT / "docs" / "standards").glob("SF-HDL-001-v*.md"))


def rules_of(tmp_path, name, text):
    f = tmp_path / f"{name}.sv"
    f.write_text(text.replace("uart_tx", name))
    return sorted({r for r, _, _ in check_style.Checker(f, "uart").run()})


def mutate(*pairs):
    text = GOOD.read_text()
    for old, new in pairs:
        assert text.count(old) == 1, f"motif absent ou multiple : {old!r}"
        text = text.replace(old, new)
    return text


def test_good_example_is_clean(tmp_path):
    assert rules_of(tmp_path, "uart_tx", GOOD.read_text()) == []


def test_norm_example_is_this_file():
    m = re.search(r"## \d+\. Exemple complet\s+```systemverilog\n(.*?)```", NORM.read_text(), re.S)
    assert m, "exemple complet introuvable dans la norme"
    assert m.group(1) == GOOD.read_text(), "l'exemple de la norme diffère de tests/style/good/uart_tx.sv"


CASES = {
    # HDL-7.7 : case
    "endcase_sans_commentaire": ([("endcase // case (tx_state_r)", "endcase")], ["HDL-7.7"]),
    "endcase_mauvais_commentaire": ([("endcase // case (tx_state_r)", "endcase // case (state)")], ["HDL-7.7"]),
    "case_sans_default": ([("\t\t\tdefault:\ttx_state_next = S_IDLE;\t\t// code hors enum : retour à l'état initial\n", "")],
                          ["HDL-7.7", "HDL-7.9"]),
    # HDL-7.8 : étiquettes
    "process_sans_etiquette": ([("always_comb begin : p_baud_cnt_next", "always_comb begin")], ["HDL-7.8"]),
    "etiquette_sans_prefixe": ([("begin : p_shift_next", "begin : shift_next_blk"), ("end : p_shift_next", "end : shift_next_blk")],
                               ["HDL-7.8"]),
    "etiquette_de_fin_absente": ([("end : p_shift_next", "end")], ["HDL-7.8"]),
    # HDL-7.9 : if / else dans always_comb
    "valeur_par_defaut_et_if_sans_else": ([(
        "\t\tif (tx_state_r == S_IDLE || baud_tick) begin\n\t\t\tbaud_cnt_next\t= '0;\n\t\tend else begin\n"
        "\t\t\tbaud_cnt_next\t= baud_cnt_r + 1'b1;\n\t\tend\n",
        "\t\tbaud_cnt_next\t= baud_cnt_r + 1'b1;\n\t\tif (tx_state_r == S_IDLE || baud_tick) begin\n"
        "\t\t\tbaud_cnt_next\t= '0;\n\t\tend\n")], ["HDL-7.9"]),
    # HDL-7.10 : sorties registrées
    "sortie_avec_logique": ([("assign tx_o\t\t= tx_r;", "assign tx_o\t\t= tx_r & ready_r;")], ["HDL-7.10"]),
    "sortie_decodee": ([("assign ready_o\t= ready_r;", "assign ready_o\t= (tx_state_r == S_IDLE);")], ["HDL-7.10"]),
    # HDL-8.x : FSM
    "type_etats_sans_nom": ([("} tx_state_t;", "} state_t;"), ("\ttx_state_t\t\t\ttx_state_r", "\tstate_t\t\t\t\ttx_state_r")],
                            ["HDL-8.2"]),
    "process_sorties_absent": ([("begin : p_tx_fsm_out", "begin : p_tx_outputs"), ("end : p_tx_fsm_out", "end : p_tx_outputs")],
                               ["HDL-8.2"]),
    "etat_sans_branche": ([("\t\t\tS_STOP: begin\n\t\t\t\tready_next\t= 1'b0;\n\t\t\t\ttx_next\t\t= 1'b1;\n\t\t\tend\n", "")],
                          ["HDL-8.3"]),
    "transition_implicite": ([(
        "\t\t\t\tif (baud_tick) begin\n\t\t\t\t\ttx_state_next\t= S_DATA;\n\t\t\t\tend else begin\n"
        "\t\t\t\t\ttx_state_next\t= S_START;\n\t\t\t\tend\n",
        "\t\t\t\tif (baud_tick) begin\n\t\t\t\t\ttx_state_next\t= S_DATA;\n\t\t\t\tend\n")],
        ["HDL-7.9", "HDL-8.4"]),
    "sortie_non_affectee": ([("\t\t\t\tready_next\t= 1'b0;\n\t\t\t\ttx_next\t\t= 1'b0;\n", "\t\t\t\tready_next\t= 1'b0;\n")],
                            ["HDL-7.9", "HDL-8.5"]),
    "sortie_de_mealy": ([("\t\t\tS_IDLE: begin\n\t\t\t\tready_next\t= 1'b1;", "\t\t\tS_IDLE: begin\n\t\t\t\tready_next\t= !valid_i;")],
                        ["HDL-8.1"]),
    "directive_default_nettype": ([("module uart_tx #(", "`default_nettype none\n\nmodule uart_tx #(")], ["HDL-5.7"]),
    "sortie_de_mealy_avec_derogation": ([(
        "\t\t\tS_IDLE: begin\n\t\t\t\tready_next\t= 1'b1;",
        "\t\t\tS_IDLE: begin\n\t\t\t\tready_next\t= !valid_i;")], []),
}


@pytest.mark.parametrize("name", list(CASES))
def test_rule(tmp_path, name):
    pairs, expected = CASES[name]
    text = mutate(*pairs)
    if name == "sortie_de_mealy_avec_derogation":
        text = text.replace("\talways_comb begin : p_tx_fsm_out",
                            "\t// sf-hdl: waive HDL-8.1 test de la dérogation\n\talways_comb begin : p_tx_fsm_out")
    assert rules_of(tmp_path, f"uart_{name}", text) == expected


# ---------------------------------------------------------------------- HDL-7.10 : irq_o (SF-REG-001 REG-7)
IRQ_TOP = """// ============================================================
// Module      : uart_irq_top
// Projet      : IP002 uart
// Description : interruption de niveau d'un top (SF-REG-001 REG-7)
// Référence   : IP002-DS-v1.0 §5
// ============================================================

module uart_irq_top (
	input	logic			clk_i,
	input	logic			rst_n_i,
	input	logic	[1:0]	is_i,
	input	logic	[1:0]	ie_i,
	output	logic			irq_o
);

	// ============================================================
	// SIGNAUX INTERNES
	// ============================================================
	logic	[1:0]	is_r, ie_r;
	logic			irq_r;

	// ============================================================
	// LOGIQUE SÉQUENTIELLE
	// ============================================================
	always_ff @(posedge clk_i) begin : p_irq_reg
		if (!rst_n_i) begin
			is_r	<= '0;
			ie_r	<= '0;
			irq_r	<= 1'b0;
		end else begin
			is_r	<= is_i;
			ie_r	<= ie_i;
			irq_r	<= |(is_r & ie_r);
		end
	end : p_irq_reg

	// ============================================================
	// SORTIES
	// ============================================================
	assign irq_o	= IRQ;

endmodule : uart_irq_top
"""


@pytest.mark.parametrize("expr, expected", [
    ("irq_r", []),                       # registrée : REG-7 v1.3, HDL-7.10
    ("|(is_r & ie_r)", ["HDL-7.10"]),    # combinatoire : refusée
])
def test_irq_output(tmp_path, expr, expected):
    f = tmp_path / "uart_irq_top.sv"
    f.write_text(IRQ_TOP.replace("IRQ", expr))
    assert sorted({r for r, _, _ in check_style.Checker(f, "uart").run()}) == expected


def test_generated_code_is_excluded(tmp_path):
    """HDL-1.6 : un fichier sous gen/ n'est pas contrôlé, même avec une sortie combinatoire."""
    import subprocess
    gen = tmp_path / "src" / "gen"
    gen.mkdir(parents=True)
    (gen / "uart_irq_top.sv").write_text(IRQ_TOP.replace("IRQ", "|(is_r & ie_r)"))
    out = subprocess.run([sys.executable, str(SF_ROOT / "bin" / "check_style.py"), "--force", "--ip", "uart",
                          str(tmp_path / "src")], capture_output=True, text=True)
    assert out.returncode == 0 and "%Style" not in out.stdout, out.stdout
