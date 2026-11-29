`timescale 1ns / 1ps
// =============================================================
// 모듈 : tick_gen
// 기능 : 100MHz 시스템 클럭을 세어서, 느린 동작에 쓸 1클럭짜리 enable 펄스 2개를 만든다.
// 위치 : drum_top 안에 1개
// -------------------------------------------------------------
//   클럭을 나누지 않는다(분주 클럭 없음). "N클럭마다 한 번 1"인 펄스만 만들고,
//   다른 모듈은 모두 같은 clk로 돌면서 이 펄스가 1인 클럭에만 일을 한다.
//     sample_en : SAMPLE_DIV(2,000)클럭마다 1  -> 50kHz, 소리 샘플 계산
//     ms_en     : MS_DIV(100,000)클럭마다 1    -> 1kHz, 버튼·스위치·7세그먼트·각종 타이머
// =============================================================
module tick_gen #(
    parameter SAMPLE_DIV = 2000,     // 소리 샘플 간격 (클럭 수) 100MHz / 2000 = 50kHz
    parameter MS_DIV     = 100000    // 1ms 간격 (클럭 수)       100MHz / 100000 = 1kHz
)(
    input  wire clk,                 // 100MHz 시스템 클럭
    input  wire rst,                 // 동기 리셋 (1이면 초기화)
    output reg  sample_en,           // 50kHz 샘플 펄스 (1클럭 폭)
    output reg  ms_en                // 1kHz 펄스 (1클럭 폭)
);
    reg [31:0] s_cnt;                // 샘플 간격 카운터 (0 ~ SAMPLE_DIV-1)
    reg [31:0] m_cnt;                // 1ms 카운터 (0 ~ MS_DIV-1)

    always @(posedge clk) begin
        if (rst) begin
            s_cnt     <= 32'd0;
            m_cnt     <= 32'd0;
            sample_en <= 1'b0;
            ms_en     <= 1'b0;
        end else begin
            if (s_cnt == SAMPLE_DIV - 1) begin      // 마지막 클럭: 펄스를 내고 처음부터 다시 셈
                s_cnt     <= 32'd0;
                sample_en <= 1'b1;
            end else begin
                s_cnt     <= s_cnt + 32'd1;
                sample_en <= 1'b0;
            end

            if (m_cnt == MS_DIV - 1) begin          // 1ms마다 한 번
                m_cnt <= 32'd0;
                ms_en <= 1'b1;
            end else begin
                m_cnt <= m_cnt + 32'd1;
                ms_en <= 1'b0;
            end
        end
    end
endmodule
