`timescale 1ns / 1ps
// =============================================================
// 모듈 : voice_hat
// 기능 : 하이햇 소리 = 잡음의 높은 성분(연속 샘플의 차이) x 감쇠.
// 위치 : drum_top 안에 2개 (u_ch 닫힌 하이햇 ASHIFT=10, u_oh 열린 하이햇 ASHIFT=12)
// -------------------------------------------------------------
//   잡음에서 바로 앞 샘플을 빼면 낮은 소리는 줄고 높은 소리만 남아서 "치익" 하는 금속 소리가 된다.
//   ASHIFT가 작으면 빨리 줄어드는 짧은 닫힌 하이햇, 크면 길게 울리는 열린 하이햇.
//   choke가 오면 소리를 바로 끊는다 (닫힌 하이햇을 치면 열린 하이햇이 멈춤, 실제 악기와 같음).
// =============================================================
module voice_hat #(
    parameter ASHIFT = 10                      // 소리가 줄어드는 시간 상수 2^ASHIFT 샘플
)(
    input  wire               clk,             // 100MHz 시스템 클럭
    input  wire               rst,             // 동기 리셋
    input  wire               sample_en,       // 50kHz 샘플 펄스
    input  wire               trig,            // 치기 (1클럭 펄스)
    input  wire               choke,           // 소리 끊기 (열린 하이햇: 닫힌 하이햇 trig가 들어옴)
    input  wire signed [11:0] noise,           // 잡음 (noise_lfsr)
    output reg  signed [11:0] wav              // 하이햇 소리 -> mixer
);
    reg [23:0] amp;                            // 소리 크기
    reg signed [11:0] nz, nz_prev;             // 이번 샘플, 지난 샘플의 잡음 값

    always @(posedge clk) begin
        if (rst) begin
            amp     <= 24'd0;
            nz      <= 12'sd0;
            nz_prev <= 12'sd0;
        end else begin
            if (trig)
                amp <= 24'hFFFFFF;             // 칠 때: 최대 크기
            else if (choke)
                amp <= 24'd0;                  // 끊기: 바로 0
            else if (sample_en)
                amp <= (amp[23:16] == 8'd0) ? 24'd0 : amp - (amp >> ASHIFT);   // 지수적으로 줄어듦

            if (sample_en) begin
                nz_prev <= nz;
                nz      <= noise;              // 샘플마다 새 잡음 값
            end
        end
    end

    wire signed [12:0] diff  = nz - nz_prev;               // 고음 성분만 남기기
    wire signed [12:0] amp_s = {1'b0, amp[23:12]};         // 크기 (양수 12비트)
    wire signed [25:0] p     = diff * amp_s;               // 고음 잡음 x 크기

    always @(posedge clk) begin
        if (rst) wav <= 12'sd0;
        else     wav <= p >>> 13;                          // 12비트로 되돌림
    end
endmodule
