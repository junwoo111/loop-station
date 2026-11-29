`timescale 1ns / 1ps
// =============================================================
// 모듈 : voice_snare
// 기능 : 스네어 드럼 소리 = 190Hz 짧은 톤(북통 울림) + 잡음(스네어 줄 소리).
// 위치 : drum_top 안에 1개 (u_sd), 안에 sine_rom 1개
// -------------------------------------------------------------
//   톤과 잡음은 각자 다른 속도로 작아진다 (톤 약 20ms, 잡음 약 41ms 시간 상수).
//   둘을 반반 섞어서 내보낸다. 잡음은 noise_lfsr의 값을 샘플마다 한 번 집어 쓴다.
// =============================================================
module voice_snare #(
    parameter [31:0] TONE_INC = 32'd16320876,  // 190Hz (= 190 x 2^32 / 50000)
    parameter        TSHIFT   = 10,            // 톤이 줄어드는 시간 상수 (약 20ms)
    parameter        NSHIFT   = 11             // 잡음이 줄어드는 시간 상수 (약 41ms)
)(
    input  wire               clk,             // 100MHz 시스템 클럭
    input  wire               rst,             // 동기 리셋
    input  wire               sample_en,       // 50kHz 샘플 펄스
    input  wire               trig,            // 치기 (1클럭 펄스)
    input  wire signed [11:0] noise,           // 잡음 (noise_lfsr)
    output reg  signed [11:0] wav              // 스네어 소리 -> mixer
);
    reg  [31:0] phase;                         // 톤의 위상
    reg  [23:0] amp_t, amp_n;                  // 톤 크기, 잡음 크기
    reg  signed [11:0] nz;                     // 샘플마다 한 번 잡은 잡음 값
    wire signed [11:0] sine;                   // 사인 표에서 읽은 값

    sine_rom u_rom (.clk(clk), .addr(phase[31:22]), .data(sine));

    always @(posedge clk) begin
        if (rst) begin
            phase <= 32'd0;
            amp_t <= 24'd0;
            amp_n <= 24'd0;
            nz    <= 12'sd0;
        end else if (trig) begin               // 칠 때: 톤과 잡음 모두 최대 크기에서 시작
            phase <= 32'd0;
            amp_t <= 24'hFFFFFF;
            amp_n <= 24'hFFFFFF;
        end else if (sample_en) begin          // 샘플마다:
            phase <= phase + TONE_INC;                                           // 톤 진행
            amp_t <= (amp_t[23:16] == 8'd0) ? 24'd0 : amp_t - (amp_t >> TSHIFT);    // 톤이 줄어듦
            amp_n <= (amp_n[23:16] == 8'd0) ? 24'd0 : amp_n - (amp_n >> NSHIFT);    // 잡음이 줄어듦
            nz    <= noise;                                                      // 새 잡음 값
        end
    end

    wire signed [12:0] at_s = {1'b0, amp_t[23:12]};    // 톤 크기 (양수 12비트)
    wire signed [12:0] an_s = {1'b0, amp_n[23:12]};    // 잡음 크기
    wire signed [24:0] pt   = sine * at_s;             // 톤 x 크기
    wire signed [24:0] pn   = nz * an_s;               // 잡음 x 크기

    always @(posedge clk) begin
        if (rst) wav <= 12'sd0;
        else     wav <= (pt >>> 13) + (pn >>> 13);   // 톤 50% + 잡음 50%
    end
endmodule
