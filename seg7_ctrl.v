`timescale 1ns / 1ps
// =============================================================
// 모듈 : seg7_ctrl
// 기능 : 7세그먼트 8자리에 고른 트랙, 모드, BPM을 보여준다.
// 위치 : drum_top 안에 1개 (ui_ctrl의 트랙/BPM, rec_ctrl의 녹음 상태 -> 7세그 핀)
// -------------------------------------------------------------
//   8자리를 1ms씩 하나씩 번갈아 켠다 (한 자리당 125Hz라서 눈에는 동시에 켜진 것처럼 보임).
//   자리 배치 (왼쪽 -> 오른쪽, idx 7 -> 0):
//     idx 7, 6 : 트랙 이름 (bd, Sd, CH, OH, r1, r2, r3, r4)
//     idx 4    : 피에조 모드(pad_mode)이면 "P"   예: "bd P 120"
//     idx 2~0  : BPM. 녹음 모드(rec_on)에서는 "rEC"
//     idx 5, 3 : 빈칸
//   고른 트랙에 녹음한 소리가 있으면(has_sel) 트랙 이름 뒤(idx 6)에 점을 켠다.
//   보드의 세그먼트와 자리 선택 핀은 모두 0일 때 켜진다 (그래서 출력에 ~를 붙임).
// =============================================================
module seg7_ctrl (
    input  wire       clk,        // 100MHz 시스템 클럭
    input  wire       rst,        // 동기 리셋
    input  wire       ms_en,      // 1kHz enable (자리 바꾸는 시점)
    input  wire [2:0] sel_trk,    // 고른 트랙 0~7 (ui_ctrl)
    input  wire [7:0] bpm,        // 빠르기 (ui_ctrl)
    input  wire       rec_on,     // 녹음 모드 (rec_ctrl)
    input  wire       has_sel,    // 고른 트랙에 녹음한 소리가 있음 (sampler)
    input  wire       pad_mode,   // 1 = 피에조 모드 (ui_ctrl)
    output reg  [6:0] seg,        // 세그먼트 {CG, CF, CE, CD, CC, CB, CA} (0 = 켬)
    output reg        dp,         // 점 (0 = 켬)
    output reg  [7:0] an          // 자리 선택 (0 = 켬), an[0] = 오른쪽 끝 자리
);
    // 문자 코드 -> 켜질 세그먼트 {g,f,e,d,c,b,a} (1 = 켬)
    // 0~9 숫자, 10 'b', 11 'd', 12 'C', 13 'H', 14 'r', 15 'E', 16 'P', 그 외 빈칸
    // ('S'는 5, 'O'는 0과 같은 모양)
    function [6:0] font;
        input [4:0] c;
        begin
            case (c)
                5'd0:    font = 7'b0111111;
                5'd1:    font = 7'b0000110;
                5'd2:    font = 7'b1011011;
                5'd3:    font = 7'b1001111;
                5'd4:    font = 7'b1100110;
                5'd5:    font = 7'b1101101;
                5'd6:    font = 7'b1111101;
                5'd7:    font = 7'b0000111;
                5'd8:    font = 7'b1111111;
                5'd9:    font = 7'b1101111;
                5'd10:   font = 7'b1111100;   // b
                5'd11:   font = 7'b1011110;   // d
                5'd12:   font = 7'b0111001;   // C
                5'd13:   font = 7'b1110110;   // H
                5'd14:   font = 7'b1010000;   // r
                5'd15:   font = 7'b1111001;   // E
                5'd16:   font = 7'b1110011;   // P
                default: font = 7'b0000000;   // 빈칸
            endcase
        end
    endfunction

    // 8비트 2진수 -> BCD 3자리 (double dabble: 5 이상인 자리에 3을 더하고 왼쪽으로 밀기를 8번)
    function [11:0] bin2bcd;
        input [7:0] b;
        integer k;
        reg [19:0] s;
        begin
            s = {12'd0, b};
            for (k = 0; k < 8; k = k + 1) begin
                if (s[11:8]  >= 4'd5) s[11:8]  = s[11:8]  + 4'd3;    // 일의 자리
                if (s[15:12] >= 4'd5) s[15:12] = s[15:12] + 4'd3;    // 십의 자리
                if (s[19:16] >= 4'd5) s[19:16] = s[19:16] + 4'd3;    // 백의 자리
                s = s << 1;
            end
            bin2bcd = s[19:8];                                      // {백, 십, 일}
        end
    endfunction

    // i번째 자리에 보여줄 문자 코드
    function [4:0] digit_char;
        input [2:0]  i;       // 자리 번호 (7 = 왼쪽 끝)
        input [2:0]  t;       // 트랙
        input [11:0] d;       // BPM (BCD)
        input        rec;     // 녹음 모드
        input        pm;      // 피에조 모드
        begin
            case (i)
                3'd7:    digit_char = t[2]        ? 5'd14 :     // r (녹음 트랙)
                                      (t == 3'd0) ? 5'd10 :     // b
                                      (t == 3'd1) ? 5'd5  :     // S
                                      (t == 3'd2) ? 5'd12 :     // C
                                                    5'd0;       // O
                3'd6:    digit_char = t[2] ? {3'd0, t[1:0]} + 5'd1 :    // 1~4
                                      (t[1] == 1'b0) ? 5'd11 : 5'd13;   // d 또는 H
                3'd4:    digit_char = pm ? 5'd16 : 5'd31;                // P (피에조 모드)
                3'd2:    digit_char = rec ? 5'd14 :                      // r
                                      (d[11:8] == 4'd0) ? 5'd31 : {1'b0, d[11:8]};   // 백의 자리 (0이면 빈칸)
                3'd1:    digit_char = rec ? 5'd15 : {1'b0, d[7:4]};      // E 또는 십의 자리
                3'd0:    digit_char = rec ? 5'd12 : {1'b0, d[3:0]};      // C 또는 일의 자리
                default: digit_char = 5'd31;                             // 빈칸
            endcase
        end
    endfunction

    wire [11:0] bcd = bin2bcd(bpm);       // BPM을 10진수 3자리로
    reg  [2:0]  idx;                      // 지금 켜는 자리 0~7

    always @(posedge clk) begin
        if (rst) begin
            idx <= 3'd0;
            an  <= 8'hFF;                 // 모두 끔
            seg <= 7'h7F;
            dp  <= 1'b1;
        end else begin
            if (ms_en) idx <= idx + 3'd1;                                   // 1ms마다 다음 자리
            an  <= ~(8'd1 << idx);                                          // idx 자리만 켬
            seg <= ~font(digit_char(idx, sel_trk, bcd, rec_on, pad_mode));  // 그 자리의 문자
            dp  <= ~(has_sel && (idx == 3'd6));   // 트랙 이름 뒤의 점
        end
    end
endmodule
