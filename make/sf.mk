# ============================================================
# sf.mk — cibles génériques d'un projet sf-tools (profils ip/board/hls), incluses par le Makefile du projet :
#     include sf-project.env
#     SF_TOOLS ?= tools/sf
#     include $(SF_TOOLS)/make/sf.mk
# Versionnées avec sf-tools : monter le sous-module suffit pour en profiter. Un projet surcharge les
# répertoires ci-dessous en les définissant avant l'include, et ajoute ses cibles après.
# ============================================================

# --- Répertoires (surchargeables) ---
SRC_DIR      ?= src
SIM_DIR      ?= sim
BUILD_DIR    ?= build
FPGA_DIR     ?= synth/fpga/arty_z7_20
ASIC_SKY130  ?= synth/asic/sky130

# Chemins des outils : configuration sf-tools (tools/sf/config/defaults.env, surchargée par
# ~/.config/sf-tools/config.env) ; une valeur passée à make ou par l'environnement reste prioritaire.
# Voir : bash tools/sf/bin/sf_config.sh
SF_GET = $(shell bash $(SF_TOOLS)/bin/sf_config.sh --get $(1))
define sf_default
ifeq ($$(origin $(1)),undefined)
$(1) := $$(call SF_GET,$(1))
endif
endef
$(foreach v,VIVADO VITIS_SETTINGS PDK_ROOT LIBRELANE COCOTB_VENV GTKWAVE,$(eval $(call sf_default,$(v))))

RTL_SRCS     = $(shell find $(SRC_DIR) -name "*.v" -o -name "*.sv" 2>/dev/null)
RDL_SRCS     = $(wildcard regs/*.rdl)
GEN_REGS     = $(SF_TOOLS)/bin/gen_regs.sh

# ============================================================
# REGISTRES — SystemRDL → PeakRDL (si regs/*.rdl existe)
# ============================================================
.PHONY: regs regs-check

regs: ## Régénérer RTL, en-tête C, doc et IP-XACT depuis regs/*.rdl
	@test -n "$(RDL_SRCS)" || { echo "Aucun regs/*.rdl"; exit 1; }
	@for f in $(RDL_SRCS); do bash $(GEN_REGS) $$f || exit 1; done

regs-check: ## Vérifier que les fichiers générés sont à jour
	@for f in $(RDL_SRCS); do bash $(GEN_REGS) --check $$f || exit 1; done

# ============================================================
# LINT
# ============================================================
.PHONY: lint lint-all

lint: regs-check ## Lint 4 passes (Verilator, Icarus, Yosys+slang, norme SF-HDL-001), paramètres par défaut
	bash $(SF_TOOLS)/bin/lint.sh -t $(TOP_MODULE) $(SRC_DIR)/

lint-all: regs-check ## Lint de chaque jeu de paramètres de PARAM_SETS (sf-project.env), norme une fois
	bash $(SF_TOOLS)/bin/lint_all.sh -t $(TOP_MODULE) $(SRC_DIR)/

# ============================================================
# LOGICIEL — conformité SF-CS-001 (si sw/ existe)
# ============================================================
.PHONY: sw-lint sw-format

SW_TARGETS ?= host arm

sw-lint: ## Conformité SF-CS-001 : compilation SF-090 (SW_TARGETS), cppcheck MISRA, clang-format
	bash $(SF_TOOLS)/bin/sw_lint.sh --targets "$(SW_TARGETS)" sw/

sw-format: ## Appliquer clang-format au C écrit à la main (sw/, hors gen/)
	bash $(SF_TOOLS)/bin/sw_lint.sh --targets "" --fix sw/

# ============================================================
# SIMULATION — cocotb
# ============================================================
.PHONY: sim sim-all sim-report wave

SIM ?= icarus
WAVES ?= 0

sim: ## Simulation cocotb — make sim [SIM=icarus|verilator] [WAVES=1]
	SIM=$(SIM) WAVES=$(WAVES) $(COCOTB_VENV)/bin/pytest $(SIM_DIR)/cocotb -v

sim-all: ## Régression cocotb sur Icarus puis Verilator
	SIM=icarus    $(COCOTB_VENV)/bin/pytest $(SIM_DIR)/cocotb -v
	SIM=verilator $(COCOTB_VENV)/bin/pytest $(SIM_DIR)/cocotb -v

sim-report: ## Résumé JSON des simulations (build/cocotb/sim_report.json), même après un échec
	python3 $(SF_TOOLS)/bin/sim_report.py --build $(BUILD_DIR)/cocotb

wave: ## Ouvrir les formes d'onde (après make sim WAVES=1) — make wave [SIM=icarus|verilator]
	$(GTKWAVE) $$(ls -t $(BUILD_DIR)/cocotb/$(SIM)/*.fst $(BUILD_DIR)/cocotb/$(SIM)/*.vcd 2>/dev/null | head -1) &

# ============================================================
# FPGA — Arty Z7-20 (Vivado batch)
# ============================================================
.PHONY: fpga fpga-ooc

FPGA_SET ?= default

fpga-ooc: ## Implémentation hors contexte du top (timing, ressources) — make fpga-ooc [FPGA_SET=jeu]
	bash $(SF_TOOLS)/bin/fpga_ooc.sh --set $(FPGA_SET)

fpga: ## Carte : synthèse + implémentation + bitstream (Vivado batch, top relié aux broches)
	@mkdir -p $(BUILD_DIR)/vivado
	cd $(BUILD_DIR)/vivado && bash -c 'source $(VITIS_SETTINGS) >/dev/null && \
		$(VIVADO) -mode batch -source $(CURDIR)/$(FPGA_DIR)/run.tcl \
		-tclargs $(PROJECT) $(TOP_MODULE) $(CURDIR)'
	@echo "[FPGA] Bitstream : $(BUILD_DIR)/fpga/board/$(TOP_MODULE).bit"

# ============================================================
# ASIC — LibreLane sky130
# ============================================================
.PHONY: asic-sky130 pdk

asic-sky130: ## Flow RTL→GDSII sky130 via LibreLane
	cd $(LIBRELANE) && nix-shell --run \
		"librelane $(CURDIR)/$(ASIC_SKY130)/config.json \
		--pdk-root $(PDK_ROOT)"

pdk: ## Télécharger le PDK sky130 (première fois)
	cd $(LIBRELANE) && nix-shell --run \
		"librelane --pdk-root $(PDK_ROOT) --pdk sky130"

# ============================================================
# UTILITAIRES
# ============================================================
.PHONY: hooks sf-config check-env clean help

hooks: ## Activer le hook git pre-commit de sf-tools (lint, regs-check, sw-lint selon les fichiers indexés)
	git config core.hooksPath $(SF_TOOLS)/hooks
	@echo "pre-commit actif (hooksPath = $(SF_TOOLS)/hooks) ; passer outre : git commit --no-verify"

sf-config: ## Afficher la configuration des chemins d'outils (et son origine)
	bash $(SF_TOOLS)/bin/sf_config.sh

check-env: ## Vérifier les outils EDA
	bash $(SF_TOOLS)/bin/check_tools.sh

clean: ## Supprimer les artefacts de build
	rm -rf $(BUILD_DIR)/* $(ASIC_SKY130)/runs/*/
	find $(SIM_DIR) -name "__pycache__" -o -name "results.xml" | xargs rm -rf

help: ## Afficher cette aide
	@echo ""
	@echo "  $(PROJECT) — top $(TOP_MODULE)"
	@echo ""
	@grep -hE '^[a-zA-Z0-9_-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
		awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-14s\033[0m %s\n",$$1,$$2}'
	@echo ""

.DEFAULT_GOAL := help
