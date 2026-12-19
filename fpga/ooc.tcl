# ============================================================
# ooc.tcl — implémentation hors contexte (out-of-context) d'une IP, Vivado en mode batch
# Synthèse, placement et routage du top seul dans la cible visée, sans broches ni système autour :
# timing et ressources de l'IP à sa fréquence cible (phase 5, rapport IMP-FPGA).
# Appelé par bin/fpga_ooc.sh (make fpga-ooc) :
#   vivado -mode batch -source ooc.tcl -tclargs <racine_projet> <top> <part> <période_ns> <dossier_sortie> \
#          <fichier_sources> [<xdc_projet>|-] [PARAM=val ...]
# Sorties dans <dossier_sortie> : rapports texte, checkpoint routé, ooc_metrics.env (lu par fpga_report.py).
# ============================================================
lassign $argv proj_root top part period out_dir src_list xdc_proj
set generics [lrange $argv 7 end]
file mkdir $out_dir
set_param general.maxThreads 4

proc metric {key value} {
	global metrics
	lappend metrics "$key=$value"
}
set metrics {}
metric top $top
metric part $part
metric period_ns $period

# --- Sources : liste écrite par fpga_ooc.sh (paquets générés en premier) ---
set fh [open $src_list r]
set files [split [string trim [read $fh]] "\n"]
close $fh
foreach f $files {
	if {[string match *.sv $f]} { read_verilog -sv $f } else { read_verilog $f }
}

# --- Synthèse hors contexte ---
set g_args {}
foreach g $generics { lappend g_args -generic $g }
if {[catch {synth_design -top $top -part $part -mode out_of_context {*}$g_args} err]} {
	metric stage synth_failed
	metric error [string map {"\n" " "} $err]
	set fh [open "$out_dir/ooc_metrics.env" w]; puts $fh [join $metrics "\n"]; close $fh
	exit 1
}

# --- Contraintes : horloge sur chaque port clk_i / clk_<dom>_i (SF-HDL-001 HDL-3.2, 3.3), puis celles du projet ---
set clk_ports [get_ports -quiet -regexp {clk(_[a-z0-9]+)?_i}]
foreach p $clk_ports {
	create_clock -name [get_property NAME $p] -period $period $p
	# l'horloge arrive d'un tampon global, comme dans un système : le timing compte son retard
	set_property HD.CLK_SRC BUFGCTRL_X0Y0 $p
}
metric clocks [llength $clk_ports]
if {$xdc_proj ne "-" && [file exists $xdc_proj]} {
	read_xdc $xdc_proj
	metric xdc $xdc_proj
} else {
	metric xdc none
}

report_utilization -file "$out_dir/utilization_synth.rpt"

# --- Implémentation ---
opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force "$out_dir/routed.dcp"

report_timing_summary -max_paths 10 -report_unconstrained -file "$out_dir/timing_summary.rpt"
report_timing -max_paths 10 -nworst 1 -delay_type max -sort_by slack -file "$out_dir/critical_paths.rpt"
report_utilization -file "$out_dir/utilization.rpt"
report_utilization -hierarchical -file "$out_dir/utilization_hier.rpt"
report_methodology -file "$out_dir/methodology.rpt"
report_drc -file "$out_dir/drc.rpt"
check_timing -file "$out_dir/check_timing.rpt"

# --- Mesures pour le rapport JSON ---
metric stage routed
set setup [get_timing_paths -quiet -max_paths 1 -delay_type max]
set hold  [get_timing_paths -quiet -max_paths 1 -delay_type min]
metric wns_ns [expr {[llength $setup] ? [get_property SLACK $setup] : "NA"}]
metric whs_ns [expr {[llength $hold]  ? [get_property SLACK $hold]  : "NA"}]
if {[llength $setup]} {
	metric crit_from [get_property STARTPOINT_PIN $setup]
	metric crit_to   [get_property ENDPOINT_PIN $setup]
	metric crit_levels [get_property LOGIC_LEVELS $setup]
	metric crit_data_ns [get_property DATAPATH_DELAY $setup]
}
set tns 0.0
foreach p [get_timing_paths -quiet -max_paths 10000 -nworst 1 -delay_type max -slack_lesser_than 0] {
	set tns [expr {$tns + [get_property SLACK $p]}]
}
metric tns_ns $tns
metric failing_endpoints [llength [get_timing_paths -quiet -max_paths 10000 -nworst 1 -delay_type max -slack_lesser_than 0]]
metric hold_failing_endpoints [llength [get_timing_paths -quiet -max_paths 10000 -nworst 1 -delay_type min -slack_lesser_than 0]]

set fh [open "$out_dir/ooc_metrics.env" w]
puts $fh [join $metrics "\n"]
close $fh
puts "OOC : routé, mesures dans $out_dir/ooc_metrics.env"
