`timescale 1ns / 1ps
// =============================================================
// 모듈 : ui_ctrl
// 기능 : 버튼 펄스를 해석해서 현재 상태(트랙, BPM, 재생, 모드)를 기억한다.
// 위치 : drum_top 안에 1개 (btn_ctrl -> ui_ctrl)
// -------------------------------------------------------------
//   BTNC 짧게       : 재생 / 정지
//   BTNU / BTND 짧게 : 이전 / 다음 트랙 (8개: bd Sd CH OH r1 r2 r3 r4, 끝에서 반대쪽으로 돎)
//                     r3, r4도 고를 수 있지만 녹음이 되지 않는 빈 트랙이다.
//   BTNL / BTNR     : BPM 5 내리기 / 올리기 (60 ~ 200, 시작 120)
//   BTND 길게 (1초)  : 스위치 모드 <-> 피에조 모드 (pad_mode). 켜면 스위치 모드.
//   hold = 1 (녹음 모드)인 동안은 재생을 멈추고, BTNC·BPM 버튼·모드 전환을 받지 않는다.
//   (녹음 모드에서 BTNC는 취소, BTNL/BTNR은 기준 크기 조절로 rec_ctrl이 쓴다)
// =============================================================
module ui_ctrl (
    input  wire       clk,       // 100MHz 시스템 클럭
    input  wire       rst,       // 동기 리셋 (bd, 120 BPM, 정지, 스위치 모드)
    input  wire [4:0] press,     // 버튼 1클럭 펄스 {C, U, D, L, R} (btn_ctrl)
    input  wire       d_long,    // BTND 길게 (btn_ctrl)
    input  wire       hold,      // 녹음 모드 (rec_ctrl의 busy)
    output reg  [2:0] sel_trk,   // 고른 트랙: 0 킥, 1 스네어, 2 닫힌 하이햇, 3 열린 하이햇, 4~7 녹음 트랙 r1~r4
    output reg  [7:0] bpm,       // 빠르기 60 ~ 200
    output reg        playing,   // 1 = 재생 중
    output reg        pad_mode   // 0 = 스위치 모드, 1 = 피에조 모드
);
    always @(posedge clk) begin
        if (rst) begin
            sel_trk  <= 3'd0;
            bpm      <= 8'd120;
            playing  <= 1'b0;
            pad_mode <= 1'b0;
        end else begin
            if (press[3]) sel_trk <= sel_trk - 3'd1;   // BTNU: 이전 트랙 (0에서 누르면 7로)
            if (press[2]) sel_trk <= sel_trk + 3'd1;   // BTND: 다음 트랙 (7에서 누르면 0으로)
            if (hold) begin
                playing <= 1'b0;                       // 녹음 모드에서는 항상 정지
            end else begin
                if (press[4]) playing <= ~playing;     // BTNC: 재생/정지
                if (press[1] && bpm > 8'd60)  bpm <= bpm - 8'd5;   // BTNL: BPM -5
                if (press[0] && bpm < 8'd200) bpm <= bpm + 8'd5;   // BTNR: BPM +5
                if (d_long)   pad_mode <= ~pad_mode;   // BTND 길게: 모드 전환
            end
        end
    end
endmodule
