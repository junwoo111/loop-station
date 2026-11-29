`timescale 1ns / 1ps
// =============================================================
// 모듈 : pad_in
// 기능 : 피에조 패드 하나(LM393 비교기 출력)를 받아서 '쳤다' 펄스(hit)를 만든다.
// 위치 : drum_top -> pad_ctrl 안에 패드마다 1개 (모두 4개)
// -------------------------------------------------------------
//   LM393 출력은 가만히 있으면 0이고, 치는 순간부터 수 ms 동안 0/1을 오가며 떨린다.
//   1) 2단 동기화: 보드 밖에서 오는 비동기 신호를 클럭에 맞춘다.
//   2) 잡음 무시: 1이 MIN_HI 클럭(1,000클럭 = 10µs) 넘게 이어져야 친 것으로 본다.
//   3) 두 번 치기 방지: 친 뒤에는 LOCK_MS(30ms) 동안 다시 받지 않는다. 그 뒤에도 입력이
//      REARM_MS(5ms) 동안 계속 0이어야 다음 타격을 받는다(armed).
//      '계속 0'은 매 클럭 확인한다: 그사이 한 클럭이라도 1이면 처음부터 다시 센다.
//      그래서 세게 쳐서 30ms보다 길게 떨려도, 떨림이 멈출 때까지 한 번으로 친다.
//   4) 전원을 켠 직후에도 입력이 5ms 동안 0이어야 받기 시작한다.
//      패드 회로를 꽂지 않으면 핀이 풀업(XDC)으로 1에 머물러서 아무것도 들어오지 않는다.
// =============================================================
module pad_in #(
    parameter MIN_HI   = 1000,     // 타격으로 인정할 최소 1 길이 (클럭, 1000 = 10µs)
    parameter LOCK_MS  = 30,       // 친 뒤 무조건 쉬는 시간 (ms)
    parameter REARM_MS = 5         // 다시 받기 전에 0이 이어져야 하는 시간 (ms)
)(
    input  wire clk,               // 100MHz 시스템 클럭
    input  wire rst,               // 동기 리셋
    input  wire ms_en,             // 1kHz enable (ms 단위 시간 세기)
    input  wire pad_raw,           // 패드 입력 (LM393 출력, 보드 밖에서 오는 비동기 신호)
    output reg  hit                // 친 순간 1클럭 펄스
);
    reg s1, s2;                         // 2단 동기화

    always @(posedge clk) begin
        s1 <= pad_raw;
        s2 <= s1;
    end

    reg        armed;                   // 1이면 다음 타격을 받을 수 있음
    reg [15:0] hi_cnt;                  // 1이 이어진 클럭 수
    reg [7:0]  lock_ms;                 // 친 뒤 지난 시간 (ms)
    reg [7:0]  low_ms;                  // 0이 이어진 시간 (ms)

    always @(posedge clk) begin
        if (rst) begin
            armed   <= 1'b0;
            hi_cnt  <= 16'd0;
            lock_ms <= LOCK_MS;         // 켠 직후에는 0이 5ms 이어지는지만 본다
            low_ms  <= 8'd0;
            hit     <= 1'b0;
        end else begin
            hit <= 1'b0;
            if (armed) begin            // ---- 타격을 기다리는 중 ----
                if (!s2)
                    hi_cnt <= 16'd0;    // 0이 되면 처음부터 (짧은 잡음 무시)
                else if (hi_cnt == MIN_HI - 1) begin
                    hit     <= 1'b1;    // 10µs 동안 계속 1: 친 것으로 인정
                    armed   <= 1'b0;
                    hi_cnt  <= 16'd0;
                    lock_ms <= 8'd0;    // 쉬는 시간 시작
                    low_ms  <= 8'd0;
                end else
                    hi_cnt <= hi_cnt + 16'd1;
            end else begin              // ---- 친 뒤 쉬는 중 ----
                if (s2)                                 low_ms <= 8'd0;     // 1이 보이면 매 클럭 다시
                else if (ms_en && low_ms != REARM_MS)   low_ms <= low_ms + 8'd1;
                if (ms_en && lock_ms != LOCK_MS)        lock_ms <= lock_ms + 8'd1;
                if (lock_ms == LOCK_MS && low_ms == REARM_MS && !s2)
                    armed <= 1'b1;      // 30ms 지났고 5ms 동안 조용함: 다시 받음
            end
        end
    end
endmodule
