// ============================================================
// Module      : implicit_bad
// Projet      : test sf-tools (tests/run_tests.sh)
// Description : contre-exemple : cible d'assign mal nommée, qui crée un net implicite (SF-HDL-001 HDL-5.7).
//               Le lint DOIT échouer (IMPLICIT bloquant).
// Référence   : SF-HDL-001 §5
// ============================================================
module implicit_bad (
	input	logic	clk_i,
	input	logic	a_i,
	output	logic	b_o
);

	// ============================================================
	// SIGNAUX INTERNES
	// ============================================================
	logic	b_r;

	// ============================================================
	// LOGIQUE SÉQUENTIELLE
	// ============================================================
	always_ff @(posedge clk_i) begin : p_b_reg
		b_r	<= a_i;
	end : p_b_reg

	// ============================================================
	// SORTIES
	// ============================================================
	assign b_oo	= b_r;

endmodule : implicit_bad
