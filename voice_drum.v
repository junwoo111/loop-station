`timescale 1ns / 1ps
// =============================================================
// 모듈 : voice_drum
// 기능 : 킥 드럼 소리를 만든다. trig가 오면 사인파를 처음부터 다시 낸다.
// 위치 : drum_top 안에 1개 (u_bd), 안에 sine_rom 1개
// -------------------------------------------------------------
//   음높이: (BASE + PENV0)Hz = 180Hz에서 시작해 BASE = 55Hz로 빠르게 떨어진다 ("둥" 하는 킥).
//   크기  : 지수적으로 줄어든다 (amp - amp/2^ASHIFT를 샘플마다 반복).
//   위상 누산기(DDS): 샘플마다 phase에 inc를 더하고, 위쪽 10비트로 사인 표를 읽는다.
//     inc = f x 2^32 / 50000  (f = 원하는 주파수, 50000 = 샘플률)
//   크기가 1/256 아래로 내려가면 0으로 만들어 소리를 완전히 끝낸다 (약 0.46초).
// =============================================================
module voice_drum #(
    parameter [31:0] BASE_INC = 32'd4724464,   // 55Hz (마지막 음높이)
    parameter [31:0] PENV0    = 32'd10737418,  // 처음에 +125Hz (= 180Hz에서 시작)
    parameter        PSHIFT   = 10,            // 음높이가 떨어지는 시간 상수 2^10 샘플 (약 20ms)
    parameter        ASHIFT   = 12             // 소리가 줄어드는 시간 상수 2^12 샘플 (약 82ms)
)(
    input  wire               clk,             // 100MHz 시스템 클럭
    input  wire               rst,             // 동기 리셋
    input  wire               sample_en,       // 50kHz 샘플 펄스
    input  wire               trig,            // 치기 (1클럭 펄스, 시퀀서 또는 패드)
    output reg  signed [11:0] wav              // 킥 소리 -2047 ~ 2047 -> mixer
);
    reg  [31:0] phase;                         // 사인파 위상 (위쪽 10비트 = 표 주소)
    reg  [31:0] penv;                          // 추가 음높이 (점점 0으로)
    reg  [23:0] amp;                           // 소리 크기 (0 ~ FFFFFF)
    wire signed [11:0] sine;                   // 사인 표에서 읽은 값

    sine_rom u_rom (.clk(clk), .addr(phase[31:22]), .data(sine));

    always @(posedge clk) begin
        if (rst) begin
            phase <= 32'd0;
            penv  <= 32'd0;
            amp   <= 24'd0;
        end else if (trig) begin               // 칠 때: 처음부터, 최대 크기, 높은 음에서 시작
            phase <= 32'd0;
            penv  <= PENV0;
            amp   <= 24'hFFFFFF;
        end else if (sample_en) begin          // 샘플마다:
            phase <= phase + BASE_INC + penv;                        // 위상 진행 (음높이 = 진행 속도)
            penv  <= penv - (penv >> PSHIFT);                        // 음높이가 내려감
            amp   <= (amp[23:16] == 8'd0) ? 24'd0 : amp - (amp >> ASHIFT);   // 크기가 줄어듦, 아주 작으면 0
        end
    end

    // 파형 x 크기 (sample_en 뒤 2클럭 안에 계산이 끝남)
    wire signed [12:0] amp_s = {1'b0, amp[23:12]};             // 크기 위쪽 12비트 (양수)
    wire signed [24:0] prod  = sine * amp_s;                   // 사인 x 크기

    always @(posedge clk) begin
        if (rst) wav <= 12'sd0;
        else     wav <= prod >>> 12;                           // 12비트로 되돌림
    end
endmodule
