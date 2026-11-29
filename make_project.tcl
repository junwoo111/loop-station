# =============================================================
# make_project.tcl : 드럼머신 Vivado 프로젝트를 한 번에 만든다.
#
#   1) 이 파일과 .v 파일 23개, nexys4ddr_drum.xdc를 모두 한 폴더에 넣는다.
#      (예: C:/fpga/drum)  폴더 경로에 한글과 빈칸이 없는 것이 좋다.
#   2) Vivado를 켜고 프로젝트는 열지 않은 상태에서 아래 Tcl Console에 입력한다.
#        cd C:/fpga/drum
#        source make_project.tcl
#   3) 끝나면 Program Device만 하면 된다.
#
#   - 파일은 프로젝트 안으로 복사되므로, 다른 컴퓨터로 옮겨도 빨간 파일이 생기지 않는다.
#   - 다시 실행하면 drum_proj 폴더를 지우고 새로 만든다.
#   - 비트스트림까지 만들지 않으려면 맨 아래 세 줄 앞에 # 를 붙인다.
# =============================================================
set here [file normalize [file dirname [info script]]]
cd $here

set srcs [lsort [glob -nocomplain *.v]]
set srcs [lsearch -all -inline -not -glob $srcs tb_*]
set xdcs [glob -nocomplain *.xdc]

if {[llength $srcs] != 23} {
    puts "경고: .v 파일이 [llength $srcs]개 있습니다 (23개여야 함). 빠진 파일이 없는지 확인하세요."
}
if {[llength $xdcs] == 0} {
    error "nexys4ddr_drum.xdc 가 이 폴더에 없습니다."
}

create_project drum_proj ./drum_proj -part xc7a100tcsg324-1 -force
import_files -fileset sources_1 $srcs
import_files -fileset constrs_1 $xdcs
set_property top drum_top [current_fileset]
update_compile_order -fileset sources_1

puts "프로젝트를 만들었습니다: $here/drum_proj/drum_proj.xpr"

# ---------- 비트스트림까지 만들기 (몇 분 걸림) ----------
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
puts "끝: [get_property STATUS [get_runs impl_1]]"
