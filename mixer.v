`timescale 1ns / 1ps
// =============================================================
// 모듈 : mixer
// 기능 : 합성음 4개와 녹음한 소리를 비율에 맞춰 더해 12비트 소리 하나로 만든다.
// 위치 : drum_top 안에 1개 (음원 -> mixer -> pwm_dac)
// -------------------------------------------------------------
//   비율: 킥 100%, 스네어 75%(50% + 25%), 닫힌·열린 하이햇 각 25%.
//         녹음한 소리(sp)는 sampler에서 이미 50%로 줄여서 들어온다.
//   곱셈 대신 오른쪽 자리 이동(>>>)으로 비율을 만든다 (>>> 1 = 1/2, >>> 2 = 1/4).
//   합은 15비트로 넉넉하게 계산하고, 12비트 범위(-2048 ~ 2047)를 넘으면 끝 값에서
//   잘라서(포화) 값이 뒤집혀 소리가 깨지는 것을 막는다.
// =============================================================
module mixer (
    input  wire               clk,     // 100MHz 시스템 클럭
    input  wire               rst,     // 동기 리셋
    input  wire signed [11:0] bd,      // 킥 (voice_drum)
    input  wire signed [11:0] sd,      // 스네어 (voice_snare)
    input  wire signed [11:0] ch,      // 닫힌 하이햇 (voice_hat)
    input  wire signed [11:0] oh,      // 열린 하이햇 (voice_hat)
    input  wire signed [12:0] sp,      // 녹음한 소리의 합 (sampler의 재생기 4개 = r1, r2 루프, 이미 50%)
    output reg  signed [11:0] mix      // 섞은 소리 -> pwm_dac
);
    // 비율을 곱한 합 (15비트라 넘치지 않음)
    wire signed [14:0] sum = bd + (sd >>> 1) + (sd >>> 2) + (ch >>> 2) + (oh >>> 2) + sp;

    always @(posedge clk) begin
        if (rst)                    mix <= 12'sd0;
        else if (sum > 15'sd2047)   mix <= 12'h7FF;   //  2047 (위로 넘치면 최댓값)
        else if (sum < -15'sd2048)  mix <= 12'h800;   // -2048 (아래로 넘치면 최솟값)
        else                        mix <= sum[11:0];
    end
endmodule
