// ============================================================
// Module      : pdemo_top
// Projet      : test sf-tools (tests/run_tests.sh)
// Description : top paramétré pour make lint-all : DEPTH_LOG2 = 0 est refusé à l'élaboration ($error),
//               comme un défaut qui n'apparaît qu'à une valeur limite de paramètre
// Référence   : SF-HDL-001 §7
// ============================================================

`default_nettype none

module pdemo_top #(
	parameter	int	unsigned	DEPTH_LOG2	= 2,
	parameter	int	unsigned	WIDTH		= 8
) (
	input	logic					clk_i,
	input	logic					rst_n_i,
	input	logic	[WIDTH-1:0]		data_i,
	output	logic	[WIDTH-1:0]		data_o
);

	// ============================================================
	// TYPES ET CONSTANTES
	// ============================================================
	if (DEPTH_LOG2 == 0) begin : gen_depth_check
		$error("pdemo_top : DEPTH_LOG2 = 0 non supporté");
	end

	localparam	int	unsigned	DEPTH	= 2 ** DEPTH_LOG2;

	// ============================================================
	// SIGNAUX INTERNES
	// ============================================================
	logic	[WIDTH-1:0]	pipe_r	[DEPTH];

	// ============================================================
	// LOGIQUE SÉQUENTIELLE
	// ============================================================
	always_ff @(posedge clk_i) begin : p_pipe_reg
		if (!rst_n_i) begin
			for (int i = 0; i < DEPTH; i++) begin
				pipe_r[i] <= '0;
			end
		end else begin
			pipe_r[0] <= data_i;
			for (int i = 1; i < DEPTH; i++) begin
				pipe_r[i] <= pipe_r[i-1];
			end
		end
	end : p_pipe_reg

	// ============================================================
	// SORTIES
	// ============================================================
	assign data_o = pipe_r[DEPTH-1];

endmodule : pdemo_top

`default_nettype wire
