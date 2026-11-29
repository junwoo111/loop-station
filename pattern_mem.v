`timescale 1ns / 1ps
// =============================================================
// 모듈 : pattern_mem
// 기능 : 8트랙 x 16칸 악보(128비트)를 기억하고, 필요한 부분을 꺼내 준다.
// 위치 : drum_top 안에 1개 (sw_edge -> pattern_mem -> step_seq / led_view / grid_draw)
// -------------------------------------------------------------
//   트랙 0~3 = 합성음 (킥, 스네어, 닫힌 하이햇, 열린 하이햇), 트랙 4~7 = 녹음한 소리 (r1~r4)
//   트랙 k의 16칸은 pat[16k+15 : 16k]에 있고, bit i = (i+1)번 칸이다.
//   전원을 켜거나 CPU RESET을 누르면 모든 칸이 꺼진 빈 악보에서 시작한다.
//   toggle             : 스위치. 선택한 트랙의 해당 칸을 0 <-> 1로 뒤집는다.
//   set_trk / set_step : 칸을 켜기만 하는 입력 (피에조 모드에서 재생 중에 친 패드를 기록).
// =============================================================
module pattern_mem (
    input  wire         clk,        // 100MHz 시스템 클럭
    input  wire         rst,        // 동기 리셋 (빈 악보)
    input  wire [15:0]  toggle,     // 뒤집을 칸 (bit i = i+1번 칸, 1클럭 펄스)
    input  wire [2:0]   sel_trk,    // 고른 트랙 (toggle이 적용될 트랙)
    input  wire [7:0]   set_trk,    // 칸을 켤 트랙들 (1인 트랙마다)
    input  wire [3:0]   set_step,   // 켤 칸 번호 0~15
    input  wire [3:0]   step,       // 지금 재생 중인 칸 0~15
    output wire [15:0]  row_bits,   // 고른 트랙의 16칸 (LED 표시용)
    output reg  [7:0]   col_bits,   // 지금 칸에서 8트랙 값 {r4, r3, r2, r1, OH, CH, SD, BD} (트리거용)
    output wire [127:0] all_bits    // 8트랙 전체 악보 (VGA 화면용)
);
    reg [127:0] pat;                // 악보 저장 (플립플롭 128개)
    reg [15:0]  row;                // 계산용 임시 변수
    integer     k;

    always @(posedge clk) begin
        if (rst) begin
            pat <= 128'd0;                              // 리셋하면 빈 악보 (모든 칸 꺼짐)
        end else begin
            for (k = 0; k < 8; k = k + 1) begin
                row = pat[16*k +: 16];                  // 트랙 k의 16칸
                if (sel_trk == k[2:0]) row = row ^ toggle;            // 고른 트랙: 젖힌 칸 뒤집기
                if (set_trk[k])        row = row | (16'd1 << set_step);   // 칸 켜기
                pat[16*k +: 16] <= row;
            end
        end
    end

    assign all_bits = pat;
    assign row_bits = pat[{sel_trk, 4'd0} +: 16];       // 고른 트랙의 16칸

    integer j;
    always @(*) begin
        for (j = 0; j < 8; j = j + 1)
            col_bits[j] = pat[{j[2:0], step}];          // 트랙 j의 지금 칸
    end
endmodule
