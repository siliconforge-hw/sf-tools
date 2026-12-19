# SF-HDL-001-v1.6 — Norme de codage RTL (SystemVerilog)

| Champ      | Valeur                                            |
|------------|---------------------------------------------------|
| Auteur     | Gaël BOYA                                         |
| Date       | 2026-12-19                                        |
| Statut     | APPLICABLE                                        |
| Portée     | Projets siliconforge qui la déclarent dans `sf-project.env` (`HDL_STANDARD=SF-HDL-001`), profil SV-synth (HDL-7.5) |
| Références | SF-CS-001 (norme C), outils `sf-tools` (contrôle automatique, §11) |

> Un projet antérieur à la norme n'a pas à être migré. Un projet peut déroger à une règle s'il le justifie dans sa documentation (et, pour le contrôle automatique, par une dérogation en ligne, §11).

Les règles sont numérotées `HDL-<section>.<n>` pour pouvoir être citées dans une revue (`reviewer-rtl`).

---

## 1. Fichiers

| Règle | Contenu |
|---|---|
| HDL-1.1 | Un module (ou package, ou interface) par fichier ; nom du fichier = nom de l'unité. |
| HDL-1.2 | Extensions : `.sv` (RTL et testbench), `.svh` (fichiers inclus). Pas de nouveau `.v`. |
| HDL-1.3 | Identifiants en anglais, `snake_case`. Commentaires en français. |
| HDL-1.4 | RTL dans `src/` (sous-dossiers autorisés par sous-bloc : `src/cpu/`, `src/bus/`…). Vérification dans `sim/`. |
| HDL-1.5 | Encodage UTF-8, fins de ligne LF, indentation par **tabulation** (largeur d'affichage 4, fixée par `.editorconfig`). |
| HDL-1.6 | **Code généré** (banc de registres PeakRDL, en-têtes, IP-XACT…) : dans un dossier `gen/` (`src/gen/`, `sw/gen/`, `docs/gen/`) ou `ipxact/`, **jamais édité à la main** ; on modifie la source (`regs/<ip>.rdl`) et on régénère. Les fichiers générés sont commités avec leur source. Les règles SF-HDL-001 et les restrictions de constructions (HDL-7.5) ne s'y appliquent pas ; ils doivent en revanche passer Verilator, Yosys + slang et Vivado, et sont toujours instanciés derrière un module écrit à la main dont les ports sont conformes. |

## 2. Nommage des modules

| Règle | Contenu | Exemple |
|---|---|---|
| HDL-2.1 | Tout module d'un projet (IP, système, démonstrateur, expérience) commence par le **préfixe du projet** (`IP_PREFIX` de `sf-project.env`), en général le nom court de l'IP ou du bloc étudié. | `uart_tx`, `uart_rx`, `rgb2gray_q8_dp` |
| HDL-2.2 | Un projet à **plusieurs modules** a un top `<préfixe>_top`. Un projet à un seul module n'a pas de `_top`. | `uart_top` ; `clk_div` seul |
| HDL-2.3 | Suffixes de rôle (liste fermée) : `_top`, `_ctrl` (contrôleur), `_regs` (banc de registres/CSR), `_fsm`, `_dp` (chemin de données), `_<bus>_wrapper` (adaptation à un bus). | `uart_regs`, `gpio_ctrl_axi_wrapper` |
| HDL-2.4 | Top de carte : `<carte>_top`. | `arty_z7_20_top` |
| HDL-2.5 | Bibliothèque commune (dépôt `rtl-common`) : préfixe `cmn_`. Ces modules sont référencés, jamais recopiés. | `cmn_sync_2ff`, `cmn_edge_detect`, `cmn_fifo_sync` |
| HDL-2.6 | Préfixe `sf_` / `SF_` réservé au niveau « siliconforge » : package global `sf_pkg`, macros globales `SF_*`, vendeur/bibliothèque dans l'IP Packager Vivado. | `sf_pkg::bool_t` |
| HDL-2.7 | Packages et interfaces : suffixes `_pkg`, `_if`. | `uart_pkg`, `axi4lite_if` |

## 3. Nommage des ports

| Règle | Contenu | Exemple |
|---|---|---|
| HDL-3.1 | Suffixe de direction obligatoire : `_i` (entrée), `_o` (sortie), `_io` (bidirectionnel). | `data_i`, `tx_o`, `gpio_io` |
| HDL-3.2 | Horloge `clk_i`, reset synchrone actif bas `rst_n_i`. | |
| HDL-3.3 | Plusieurs domaines : `clk_<dom>_i`, `rst_<dom>_n_i`. | `clk_sys_i`, `rst_sys_n_i` |
| HDL-3.4 | Bus AXI : préfixe `s_axi_` (esclave) / `m_axi_` (maître) + nom du signal AXI + direction, pour l'inférence automatique dans l'IP Packager. | `s_axi_awvalid_i`, `s_axi_awready_o` |
| HDL-3.5 | Ordre des suffixes : **nom → polarité (`_n`) → direction (`_i`/`_o`)**. | `cs_n_o`, `rst_n_i` |

## 4. Nommage des signaux, types et instances

| Règle | Contenu | Exemple |
|---|---|---|
| HDL-4.1 | Registre : `_r` ; valeur suivante : `_next` ; actif bas : `_n`. Ordre : nom → polarité → `_r`. | `state_r`, `state_next`, `cs_n_r` |
| HDL-4.2 | Synchroniseur CDC : `_meta` (1er étage), `_sync` (sortie). | `btn_meta`, `btn_sync` |
| HDL-4.3 | Étages de retard/pipeline : `_d1`, `_d2`… | `valid_d1` |
| HDL-4.4 | Paramètres et `localparam` : `UPPER_SNAKE_CASE`. | `DATA_W`, `CLK_DIV` |
| HDL-4.5 | Types : suffixe `_t`. États de FSM : préfixe `S_` ; type d'états `<nom>_state_t` (HDL-8.2). | `tx_state_t`, `S_IDLE` |
| HDL-4.6 | Instances : `u_<module>` (suffixe `_<n>` si plusieurs). Blocs `generate` : `gen_<nom>`. | `u_uart_tx`, `gen_pins` |
| HDL-4.7 | Macros `` `define `` : préfixe de l'IP en majuscules, et seulement pour ce qu'un `parameter` ne peut pas faire. | `` `UART_DEBUG `` |

## 5. Mise en forme

### 5.1 Déclaration du module

Principe : les champs qui définissent un signal sont lus en colonnes. Exemple (`→` = une tabulation, largeur 4) :

```
→input→logic→→→clk_i,
→input→logic→[7:0]→data_i,→→→→// octet à émettre
→output→logic→→→tx_o
```

donne à l'affichage :

```
    input   logic           clk_i,
    input   logic   [7:0]   data_i,             // octet à émettre
    output  logic           tx_o
```

| Règle | Contenu |
|---|---|
| HDL-5.1 | Colonnes **direction → type → largeur → nom**, séparées par **une ou plusieurs tabulations** : le nombre de tabulations varie d'une ligne à l'autre pour que chaque champ commence à la **même colonne** dans tout le bloc (affichage en largeur 4). La colonne largeur reste présente même pour 1 bit (tabulations à la place). |
| HDL-5.2 | Virgule **en fin de ligne**, collée au nom ; pas de virgule après le dernier port. |
| HDL-5.3 | Ports regroupés par interface, chaque groupe précédé d'un commentaire (`// Horloge et reset`, `// Interface AXI4-Lite`…). Commentaire de fin de ligne pour décrire un port si besoin. |
| HDL-5.4 | Paramètres dans `#( … )`, une ligne par paramètre, même alignement : `parameter → type → nom → = valeur`. |

### 5.2 Corps du module

| Règle | Contenu |
|---|---|
| HDL-5.5 | Tout le corps est indenté d'**une tabulation** par rapport à `module` ; une ligne vide après `);` et avant `endmodule`. |
| HDL-5.6 | Fin de module : `endmodule : <nom_du_module>` (idem `endpackage : <nom>`, `endinterface : <nom>`). |
| HDL-5.7 | **Aucune directive `` `default_nettype ``** dans `src/`. Avec `` `default_nettype none ``, un port `input logic` n'a plus de type de net : c'est illégal en SystemVerilog (un port d'entrée déclaré par son seul type de données est un net du type par défaut), et Vivado le refuse, comme les outils commerciaux stricts. Les nets implicites (connexion d'instance ou cible d'`assign` mal nommée) sont détectés par le lint : `IMPLICIT` de Verilator est bloquant. |
| HDL-5.8 | Même principe d'alignement pour les **déclarations de signaux internes** (type → largeur → nom), les paramètres (`parameter` → type → nom → `= valeur`) et les commentaires de fin de ligne d'un même bloc. Dans un bloc d'affectations, les `<=` / `=` sont alignés de la même façon. `begin` sur la même ligne que `if`/`else`/`always_ff`. |
| HDL-5.9 | Une instruction par ligne (exception : `case` dont chaque branche tient sur une ligne). |

## 6. Commentaires

### 6.1 En-tête de fichier (obligatoire)

```systemverilog
// ============================================================
// Module      : uart_tx
// Projet      : IP002 uart
// Description : Émetteur série 8N1, débit fixé par CLK_DIV
// Référence   : IP002-DS-v1.0 §4.2, IP002-TS-v1.0 §2
// ============================================================
```

Le champ `Projet` donne l'identifiant du projet (`IPnnn`, `EXPnnn`…) et son préfixe ; l'ancien nom de champ `IP` reste accepté.

Pas d'auteur ni de date dans l'en-tête : git les connaît, et ils deviennent faux.

### 6.2 Séparateurs de sections

Deux niveaux seulement :

```systemverilog
	// ============================================================
	// FSM D'ÉMISSION                          ← niveau 1, majuscules
	// ============================================================

	// ---- Compteur de bits ----              ← niveau 2
```

Ordre des sections de niveau 1 dans un module (omettre celles qui sont vides) :

1. `TYPES ET CONSTANTES` (typedef, localparam)
2. `SIGNAUX INTERNES`
3. `LOGIQUE SÉQUENTIELLE` / un bloc par fonction (`FSM …` : registre d'état, `REGISTRES …`)
4. `LOGIQUE COMBINATOIRE`
5. `INSTANCES`
6. `SORTIES`
7. `ASSERTIONS` (sous `` `ifndef SYNTHESIS ``)

### 6.3 Commentaires de ligne ou de portion de code

| Règle | Contenu |
|---|---|
| HDL-6.1 | Expliquer le **pourquoi** (choix, contrainte, cas limite), pas le *quoi* que le code dit déjà. |
| HDL-6.2 | Citer la spec quand une ligne implémente une exigence précise : `// DS §5.3 : W1C`, `// REQ-012`. |
| HDL-6.3 | Commentaire de fin de ligne aligné par tabulation ; au-dessus du code si plus d'une ligne. |
| HDL-6.4 | Étiquettes normalisées, en majuscules suivies de `:` : `TODO:` (à faire), `FIXME:` (connu faux), `NOTE:` (subtilité), `BUG-RTL-xxx:` (référence au TR). `TODO`/`FIXME` interdits dans un tag de release. |
| HDL-6.5 | Dérogation lint : `/* verilator lint_off <RÈGLE> */ … /* verilator lint_on <RÈGLE> */` avec, sur la ligne au-dessus, la raison. |
| HDL-6.6 | Pas de code commenté dans `src/` : git garde l'historique. |

## 7. Constructions

Règles de sens (ce que le code fait), complémentaires de la mise en forme. HDL-7.5 définit le **profil SV-synth** : le sous-ensemble de SystemVerilog accepté par toute la chaîne (Verilator, Icarus 12, Yosys + slang, Vivado, LibreLane avec `USE_SLANG`).

| Règle | Contenu |
|---|---|
| HDL-7.1 | Toute `function` ou `task` est **`automatic`**, avec un type de retour explicite : `function automatic logic [7:0] merge(input logic [7:0] cur);`. Dans un module comme dans un package, une fonction est statique par défaut (Verilog comme SystemVerilog) : ses arguments et variables locales n'existent qu'en un exemplaire, partagé par tous les appels. Appelée depuis plusieurs blocs `always`, elle donne une variable pilotée par plusieurs processus. Verilator `-Wall` et Icarus l'acceptent sans rien dire ; Yosys + slang (frontend du flow ASIC) signale *multiple conflicting drivers*, que le lint siliconforge traite comme une erreur. Cas réel : IP-001, BUG-RTL-008. |
| HDL-7.2 | Logique séquentielle dans `always_ff` (affectations `<=` uniquement) ; logique combinatoire dans `always_comb` (affectations `=` uniquement). Chaque signal d'un `always_comb` est affecté explicitement sur chaque chemin (HDL-7.9) : pas de valeur par défaut en tête de bloc. Pas de `always` nu ni `always @(*)` dans `src/`. |
| HDL-7.3 | Pas de latch : tout signal affecté dans un `always_comb` reçoit une valeur sur tous les chemins (HDL-7.9) ; tout `case` a une branche `default` (HDL-7.7). |
| HDL-7.4 | Reset synchrone actif bas (`rst_n_i`). La DS décrit le reset en entier, car c'est le contrat de l'intégrateur, qui ne lit pas la norme : synchronisme et polarité, durée minimale d'assertion, contrainte de désassertion (synchrone à l'horloge), valeur de chaque sortie pendant et après le reset, valeur de chaque registre (renvoi à la doc générée de la carte), état initial de chaque FSM, comportement du bus pendant le reset (liste de la méthode, section « Horloge et reset » de la DS). |
| HDL-7.5 | **Profil SV-synth** dans `src/` (hors `src/gen/`, HDL-1.6). Autorisés : `logic`, `always_ff`, `always_comb`, `typedef enum`, `localparam`, paramètres typés, `'0`, tableaux packés, `package`/`import`, `typedef struct packed` (y compris dans les ports), `unique`/`priority case`. Interdits : `interface`/`modport` (Icarus 12, et cocotb ne pilote pas une interface en port de top), `struct` non packé, `union`, classes, `initial`, délais `#`, `$display`. Assertions SVA seulement dans `sim/` ou sous `` `ifndef SYNTHESIS ``. Ports du module top : types simples ou `struct packed`. |
| HDL-7.6 | Pas de logique dans les connexions d'instance (pas de `.en_i(~busy)`) : passer par un signal nommé. |
| HDL-7.7 | Tout `case` (`casez`) a une branche `default` et se ferme par `endcase // case (<expression>)`, l'expression étant celle de l'ouverture : on retrouve le `case` qui se ferme. |
| HDL-7.8 | Tout `always_ff` / `always_comb` est étiqueté par un nom significatif préfixé `p_`, répété à la fin du bloc : `always_comb begin : p_shift_next` … `end : p_shift_next`. Process d'une FSM : HDL-8.2. |
| HDL-7.9 | Dans un `always_comb`, tout `if` a un `else` (une suite `else if` se termine par `else`), et chaque branche affecte **tous** les signaux du bloc : le code montre la valeur de chaque signal sur chaque chemin, sans valeur par défaut en tête de bloc. Un bloc qui affecte trop de signaux se découpe en plusieurs process. Dans un `always_ff`, le `else` est facultatif (absence d'affectation = maintien de la valeur). |
| HDL-7.10 | **Sorties registrées** : dans un module qui a une horloge, chaque port de sortie est piloté directement par un registre (`assign data_o = data_r;`, sélections de bits et concaténations de registres admises) ou par la sortie d'un sous-module (elle-même registrée). Aucune logique entre le registre et le port : timing prévisible aux frontières, pas de glitch, pas de boucle combinatoire à l'intégration. Pour ne pas ajouter de cycle, le registre se calcule depuis l'état suivant (`ready_r <= ready_next`, HDL-8.6) quand celui-ci est accessible ; sinon (ex. `irq_o` d'un banc de registres généré, SF-REG-001 REG-7), la sortie a un cycle de retard, que la DS précise. Exceptions : module purement combinatoire (sans horloge) ; signal de handshake qui doit réagir dans le cycle d'une entrée, par dérogation justifiée (`// sf-hdl: waive HDL-7.10 <raison>`). |

## 8. Machines à états

Une FSM se lit comme son graphe d'état (diagramme de la DS) : un process par rôle, une branche par état, toutes les transitions et toutes les sorties écrites dans chaque branche. Une FSM est reconnue à son type : un `enum` dont tous les membres sont préfixés `S_`.

| Règle | Contenu |
|---|---|
| HDL-8.1 | **Machine de Moore par défaut** : les sorties ne dépendent que de l'état. Une sortie de Mealy (qui lit une entrée) n'est admise que si elle doit réagir dans le cycle même de l'entrée (ex. débit d'une donnée par cycle), par dérogation justifiée : `// sf-hdl: waive HDL-8.1 <raison>`. |
| HDL-8.2 | **Trois process**, nommés d'après la FSM `<nom>` : `p_<nom>_fsm_next` (`always_comb`, transitions : ne calcule que `<nom>_state_next`), `p_<nom>_fsm_reg` (`always_ff`, registre d'état `<nom>_state_r`, et les sorties registrées de la FSM), `p_<nom>_fsm_out` (`always_comb`, sorties). Type `<nom>_state_t`. Les compteurs et registres à décalage pilotés par la FSM sont un chemin de données, dans leurs propres process. |
| HDL-8.3 | `p_<nom>_fsm_next` et `p_<nom>_fsm_out` sont un `case` sur l'état (`<nom>_state_r`, ou `<nom>_state_next` pour des sorties registrées, HDL-8.6) avec **une branche par état** de l'`enum`, plus `default` (code hors `enum` : retour à l'état initial). |
| HDL-8.4 | Dans chaque état, **toutes les transitions** sont écrites, y compris le maintien : `else <nom>_state_next = <nom>_state_r;` ou l'état nommé (`= S_IDLE;`). Aucune transition implicite. |
| HDL-8.5 | Dans chaque état (et dans `default`), **toutes les sorties** du process `p_<nom>_fsm_out` sont affectées. |
| HDL-8.6 | Une sortie de FSM qui quitte le module est registrée (HDL-7.10) sans cycle de retard : `p_<nom>_fsm_out` la décode depuis `<nom>_state_next`, et `p_<nom>_fsm_reg` la registre au même front que l'état. |

Squelette (exemple complet : §9) :

```systemverilog
	typedef enum logic [1:0] {S_IDLE, S_RUN} ctl_state_t;
	ctl_state_t			ctl_state_r, ctl_state_next;
	logic				busy_r, busy_next;

	always_ff @(posedge clk_i) begin : p_ctl_fsm_reg
		if (!rst_n_i) begin
			ctl_state_r	<= S_IDLE;
			busy_r		<= 1'b0;
		end else begin
			ctl_state_r	<= ctl_state_next;
			busy_r		<= busy_next;
		end
	end : p_ctl_fsm_reg

	always_comb begin : p_ctl_fsm_next
		unique case (ctl_state_r)
			S_IDLE: begin
				if (start_i) begin
					ctl_state_next	= S_RUN;
				end else begin
					ctl_state_next	= S_IDLE;
				end
			end
			S_RUN: begin
				if (done) begin
					ctl_state_next	= S_IDLE;
				end else begin
					ctl_state_next	= S_RUN;
				end
			end
			default:	ctl_state_next = S_IDLE;
		endcase // case (ctl_state_r)
	end : p_ctl_fsm_next

	always_comb begin : p_ctl_fsm_out
		unique case (ctl_state_next)
			S_IDLE:		busy_next = 1'b0;
			S_RUN:		busy_next = 1'b1;
			default:	busy_next = 1'b0;
		endcase // case (ctl_state_next)
	end : p_ctl_fsm_out

	assign busy_o	= busy_r;
```

## 9. Exemple complet

```systemverilog
// ============================================================
// Module      : uart_tx
// Projet      : IP002 uart
// Description : Émetteur série 8N1, LSB en premier, débit = f(clk_i) / CLK_DIV
// Référence   : IP002-DS-v1.0 §4.2
// ============================================================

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
```

Exemple vérifié : lint 4 passes sans écart ni warning (norme comprise), deux trames 8N1 consécutives validées en cocotb sur Icarus et Verilator (durée et valeur de chaque bit, `ready_o`). Il est aussi le cas de référence des tests de sf-tools (`tests/style/good/uart_tx.sv`, identique à ce bloc).
Le modèle vierge correspondant est `templates/module.sv` de sf-tools.

## 10. Compatibilité outils

Vérifiée le 2026-10-19 : `endmodule : <nom>`, ports alignés par tabulations et suffixes `_i`/`_o` : acceptés par Verilator 5.052 (`-Wall`), Icarus 12 et 14-dev (`-g2012`), Yosys 0.70 + slang. Non valide en Verilog-2005 : ces règles supposent le profil SV-synth.

HDL-7.1 (vérifiée le 2026-10-21) : fonction statique appelée depuis deux `always_ff` → aucun message de Verilator 5.052 `-Wall` ni d'Icarus 12 ; `Warning: multiple conflicting drivers` avec Yosys 0.70 + slang. Version `automatic` : propre sur les trois outils.

HDL-5.7 (vérifiée le 2026-12-19) : `` `default_nettype none `` suivi de ports `input logic` est refusé par Vivado 2024.2 (« [Synth 8-6735] net type must be explicitly specified for 'clk_i' when default_nettype is none ») ; Verilator 5.053, Icarus 12 et 14-dev et Yosys + slang l'acceptaient par tolérance. Sans la directive, le même code est accepté par les cinq outils. Une directive placée après la liste des ports est refusée par Icarus et slang (interdite dans un module). Net implicite sans la directive : Verilator `-Wall` le signale (`IMPLICIT`), slang et Vivado non.

HDL-7.8 (vérifiée le 2026-11-19) : `begin : p_<nom>` … `end : p_<nom>` sur `always_ff` et `always_comb` accepté par Verilator 5.053, Icarus 12 et 14-dev, Yosys 0.70 avec et sans slang.

## 11. Contrôle automatique

Le script `bin/check_style.py` de sf-tools vérifie les règles suivantes sur les fichiers `.sv` :

| Vérifiées | Non vérifiées (revue `reviewer-rtl`) |
|---|---|
| HDL-1.1, 1.3 (noms d'unités), 1.5, 1.6 (exclusion de `gen/` ; le hook refuse l'édition d'un fichier généré) · 2.1 (si le préfixe d'IP est connu), 2.7 · 3.1, 3.2 · 4.1 (cibles de `<=` dans `always_ff`), 4.4, 4.5, 4.6 · 5.1, 5.2, 5.4, 5.5, 5.6, 5.7, 5.8 · 6.1, 6.2, 6.4, 6.6 (heuristique) · 7.1, 7.7, 7.8, 7.9, 7.10 (heuristique) · 8.1 (heuristique), 8.2, 8.3, 8.4, 8.5 | 1.2, 1.4 · 2.2 à 2.6 · 3.3 à 3.5 · 4.2, 4.3, 4.7 · 5.3, 5.9 · 6.3, 6.5 · 7.4 à 7.6 · 8.4 face au graphe de la DS, 8.6 |

- HDL-7.2 et 7.3 sont couvertes par les autres passes du lint : Verilator (`BLKSEQ`, `COMBDLY`, `LATCH`, `CASEINCOMPLETE`) et Yosys (latch, boucle combinatoire, *multiple conflicting drivers*).
- **Activation** : le contrôle s'applique quand le fichier `sf-project.env` à la racine du projet contient `HDL_STANDARD=SF-HDL-001` ; le préfixe d'IP (HDL-2.1) y est lu dans `IP_PREFIX=<ip>`. (Repli pour les projets plus anciens : un `CLAUDE.md` racine avec la ligne `| Norme de codage | SF-HDL-001 … |` et une ligne `| Préfixe IP | `<ip>` |` ; une simple mention du nom ne suffit pas.)
- **Où** : 4ᵉ passe de `bin/lint.sh` (`make lint`, échec en cas d'écart) ; avec le plugin Claude Code siliconforge, aussi après chaque écriture d'un `.sv` sous `src/`/`rtl/`.
- **Dérogation** : `// sf-hdl: waive HDL-x.y raison` sur la ligne concernée ou celle du dessus ; `// sf-hdl: waive-file HDL-x.y raison` pour tout le fichier. La raison est obligatoire (vérifiée en revue).
- **Forcer / couper** : `lint.sh --style` (même sans déclaration), `lint.sh --no-style`.
- Analyse par expressions régulières, et pour HDL-7.7 à 8.5 par une analyse structurelle des process (`bin/sv_struct.py` : arbre begin/if/case, signaux affectés sur tous les chemins) : elle suppose du code proche de la norme (déclarations ANSI, une déclaration par ligne) et ne remplace pas la revue.
- Heuristiques : HDL-7.10 accepte comme registre une cible de `<=` ou un signal relié à une instance ; HDL-8.1 signale un process de sorties qui lit un port d'entrée, ou un signal d'`assign` qui en lit un (un niveau). La revue vérifie le reste, et HDL-8.4 face au graphe d'état de la DS.

## 12. Historique

| Version | Date | Changements |
|---|---|---|
| 1.0 | 2026-10-19 | Création ; HDL-5.1/5.8 précisées (tabulations multiples pour aligner les champs) ; §9 contrôle automatique |
| 1.1 | 2026-10-21 | §7 Constructions : HDL-7.1 fonctions et tâches `automatic` (retour d'expérience IP-001 BUG-RTL-008), HDL-7.2 à 7.6 reprises du profil SV-synth ; §8 à §11 renumérotées |
| 1.2 | 2026-10-22 | HDL-1.6 : code généré (dossiers `gen/`), exclu de la norme, jamais édité à la main ; HDL-7.5 précisée |
| 1.3 | 2026-10-22 | Norme autonome, publiée avec sf-tools : profil SV-synth défini dans HDL-7.5 ; activation par `sf-project.env` ; §10 à jour (`bin/check_style.py` de sf-tools) |
| 1.4 | 2026-10-28 | Catégories de projets : HDL-2.1 / 2.2 parlent du préfixe du **projet** (IP, système, démonstrateur, expérience) ; en-tête de fichier : champ `Projet` (`IP` toujours accepté) |
| 1.5 | 2026-11-19 | (sf-tools 0.14.1 : HDL-7.10 précise le cas où l'état suivant n'est pas accessible, cohérent avec SF-REG-001 v1.3 REG-7 ; titre de la §10 sans date.) §8 Machines à états (HDL-8.1 à 8.6 : Moore par défaut, trois process `p_<nom>_fsm_next` / `_reg` / `_out`, une branche par état, toutes les transitions et toutes les sorties dans chaque état, sorties registrées sans cycle de retard) ; HDL-7.7 `case` : `default` et `endcase // case (<expr>)` ; HDL-7.8 process étiquetés `p_` (étiquette répétée en fin de bloc) ; HDL-7.9 `if` toujours suivi d'un `else` dans `always_comb`, plus de valeurs par défaut en tête ; HDL-7.10 sorties de module registrées ; HDL-7.4 : description complète du reset dans la DS ; HDL-7.2 / 7.3 alignées ; exemple complet réécrit (§9) ; §9 à §12 renumérotées |
| 1.6 | 2026-12-19 | HDL-5.7 : plus de `` `default_nettype `` (avec `none`, les ports `input logic` sont illégaux et Vivado les refuse) ; nets implicites détectés par le lint (`IMPLICIT` bloquant) ; exemple complet (§9) et modèle sans la directive |
