// ============================================================
// Module      : uart_tx
// Projet      : IP002 uart
// Description : Émetteur série 8N1, LSB en premier, débit = f(clk_i) / CLK_DIV
// Référence   : IP002-DS-v1.0 §4.2
// ============================================================

`default_nettype none

module uart_tx #(
	parameter	int	unsigned	CLK_DIV	= 16	// cycles d'horloge par bit (>= 2)
) (
	// Horloge et reset
	input	logic			clk_i,
	input	logic			rst_n_i,
	// Flux de données (handshake valid/ready)
	input	logic	[7:0]	data_i,				// octet à émettre
	input	logic			valid_i,
	output	logic			ready_o,
	// Ligne série
	output	logic			tx_o				// au repos à 1
);

	// ============================================================
	// TYPES ET CONSTANTES
	// ============================================================
	localparam	int	unsigned	CNT_W	= $clog2(CLK_DIV);

	typedef enum logic [1:0] {S_IDLE, S_START, S_DATA, S_STOP} tx_state_t;

	// ============================================================
	// SIGNAUX INTERNES
	// ============================================================
	tx_state_t			tx_state_r, tx_state_next;
	logic	[CNT_W-1:0]	baud_cnt_r, baud_cnt_next;
	logic	[2:0]		bit_cnt_r, bit_cnt_next;
	logic	[7:0]		shift_r, shift_next;
	logic				baud_tick;
	logic				ready_r, ready_next;
	logic				tx_r, tx_next;

	// ============================================================
	// LOGIQUE SÉQUENTIELLE
	// ============================================================

	// ---- FSM d'émission : registre d'état et sorties registrées ----
	always_ff @(posedge clk_i) begin : p_tx_fsm_reg
		if (!rst_n_i) begin
			tx_state_r	<= S_IDLE;
			ready_r		<= 1'b1;
			tx_r		<= 1'b1;
		end else begin
			tx_state_r	<= tx_state_next;
			ready_r		<= ready_next;
			tx_r		<= tx_next;
		end
	end : p_tx_fsm_reg

	// ---- Chemin de données ----
	always_ff @(posedge clk_i) begin : p_datapath_reg
		if (!rst_n_i) begin
			baud_cnt_r	<= '0;
			bit_cnt_r	<= '0;
			shift_r		<= '0;
		end else begin
			baud_cnt_r	<= baud_cnt_next;
			bit_cnt_r	<= bit_cnt_next;
			shift_r		<= shift_next;
		end
	end : p_datapath_reg

	// ============================================================
	// LOGIQUE COMBINATOIRE
	// ============================================================

	// ---- FSM d'émission : transitions ----
	always_comb begin : p_tx_fsm_next
		unique case (tx_state_r)
			S_IDLE: begin
				if (valid_i) begin
					tx_state_next	= S_START;
				end else begin
					tx_state_next	= S_IDLE;
				end
			end
			S_START: begin
				if (baud_tick) begin
					tx_state_next	= S_DATA;
				end else begin
					tx_state_next	= S_START;
				end
			end
			S_DATA: begin
				if (baud_tick && bit_cnt_r == 3'd7) begin
					tx_state_next	= S_STOP;
				end else begin
					tx_state_next	= S_DATA;
				end
			end
			S_STOP: begin
				if (baud_tick) begin
					tx_state_next	= S_IDLE;
				end else begin
					tx_state_next	= S_STOP;
				end
			end
			default:	tx_state_next = S_IDLE;		// code hors enum : retour à l'état initial
		endcase // case (tx_state_r)
	end : p_tx_fsm_next

	// ---- FSM d'émission : sorties (Moore, décodées depuis l'état suivant puis registrées) ----
	always_comb begin : p_tx_fsm_out
		unique case (tx_state_next)
			S_IDLE: begin
				ready_next	= 1'b1;
				tx_next		= 1'b1;
			end
			S_START: begin
				ready_next	= 1'b0;
				tx_next		= 1'b0;
			end
			S_DATA: begin
				ready_next	= 1'b0;
				tx_next		= shift_next[0];	// DS §4.2 : LSB en premier
			end
			S_STOP: begin
				ready_next	= 1'b0;
				tx_next		= 1'b1;
			end
			default: begin
				ready_next	= 1'b1;
				tx_next		= 1'b1;
			end
		endcase // case (tx_state_next)
	end : p_tx_fsm_out

	// ---- Générateur de débit ----
	assign baud_tick	= (baud_cnt_r == CNT_W'(CLK_DIV - 1));

	always_comb begin : p_baud_cnt_next
		// NOTE: compteur maintenu à 0 au repos pour que le bit de start dure exactement CLK_DIV cycles
		if (tx_state_r == S_IDLE || baud_tick) begin
			baud_cnt_next	= '0;
		end else begin
			baud_cnt_next	= baud_cnt_r + 1'b1;
		end
	end : p_baud_cnt_next

	// ---- Registre à décalage et compteur de bits ----
	always_comb begin : p_shift_next
		if (tx_state_r == S_IDLE && valid_i) begin
			shift_next		= data_i;
			bit_cnt_next	= '0;
		end else if (tx_state_r == S_DATA && baud_tick) begin
			shift_next		= {1'b0, shift_r[7:1]};	// DS §4.2 : LSB en premier
			bit_cnt_next	= bit_cnt_r + 1'b1;
		end else begin
			shift_next		= shift_r;
			bit_cnt_next	= bit_cnt_r;
		end
	end : p_shift_next

	// ============================================================
	// SORTIES
	// ============================================================
	assign ready_o	= ready_r;
	assign tx_o		= tx_r;

endmodule : uart_tx

`default_nettype wire
