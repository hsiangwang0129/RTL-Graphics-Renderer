read_file -type verilog {core.v}
set_option top core
set_option enableSV yes
current_goal Group_Run -goal {lint/lint_rtl lint/lint_rtl_enhanced} -top core
run_goal
write_report spyglass_violations > sg_violations.rpt
exit -force

