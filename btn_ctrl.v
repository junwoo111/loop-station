`timescale 1ns / 1ps
// =============================================================
// 모듈 : btn_ctrl
// 기능 : 버튼 5개를 클럭에 동기화하고 떨림(바운스)을 걸러서 1클럭짜리 펄스로 바꾼다.
//        BTNC와 BTND는 짧게 누름과 길게 누름을 구분한다.
// 위치 : drum_top 안에 1개 (btn_ctrl -> ui_ctrl, rec_ctrl)
// -------------------------------------------------------------
//   떨림 제거: 1ms마다 버튼 값을 기록해서 8ms 동안 계속 같은 값이면 눌림/뗌으로 판단한다.
//   BTNU, BTNL, BTNR : 누르는 순간 press 펄스
//   BTNC : 짧게 눌렀다 떼면 뗄 때 press[4] 펄스 (재생/정지)
//          LONG_MS(0.5초) 이상 누르고 있으면 그 순간 c_long 펄스 (녹음), 뗄 때는 펄스 없음
//   BTND : 짧게 눌렀다 떼면 뗄 때 press[2] 펄스 (다음 트랙)
//          LONG_D_MS(1초) 이상 누르고 있으면 그 순간 d_long 펄스 (스위치 모드 <-> 피에조 모드),
//          뗄 때는 펄스 없음 (그래서 길게 누르면 트랙이 바뀌지 않는다)
//   any_down : 버튼이 하나라도 눌려 있으면 1 (녹음할 때 버튼 '딸깍' 소리를 거르는 데 씀)
// =============================================================
module btn_ctrl #(
    parameter LONG_MS   = 500,     // BTNC '길게' 기준 (ms)
    parameter LONG_D_MS = 1000     // BTND '길게' 기준 (ms)
)(
    input  wire       clk,         // 100MHz 시스템 클럭
    input  wire       rst,         // 동기 리셋
    input  wire       ms_en,       // 1kHz enable
    input  wire [4:0] btn_raw,     // 보드 버튼 {BTNC, BTNU, BTND, BTNL, BTNR} (비동기, 누르면 1)
    output wire [4:0] press,       // 1클럭 펄스 {C 짧게, U, D 짧게, L, R}
    output reg        c_long,      // BTNC 길게 (1클럭 펄스)
    output reg        d_long,      // BTND 길게 (1클럭 펄스)
    output wire       any_down     // 버튼이 하나라도 눌려 있음 (떨림을 거르기 전 값도 포함)
);
    reg [4:0] s1, s2;            // 2단 동기화

    always @(posedge clk) begin
        s1 <= btn_raw;
        s2 <= s1;
    end

    // ---------- 떨림 제거 ----------
    reg [7:0] hist0, hist1, hist2, hist3, hist4;   // 버튼마다 최근 8ms 값 (1ms에 1비트)
    reg [4:0] state;             // 눌려 있음
    reg [4:0] rise;              // 눌린 순간
    reg [4:0] fall;              // 뗀 순간
    wire [4:0] all1 = {hist4 == 8'hFF, hist3 == 8'hFF, hist2 == 8'hFF, hist1 == 8'hFF, hist0 == 8'hFF};   // 8ms 계속 눌림
    wire [4:0] all0 = {hist4 == 8'h00, hist3 == 8'h00, hist2 == 8'h00, hist1 == 8'h00, hist0 == 8'h00};   // 8ms 계속 뗌

    always @(posedge clk) begin
        if (rst) begin
            hist0 <= 8'd0; hist1 <= 8'd0; hist2 <= 8'd0; hist3 <= 8'd0; hist4 <= 8'd0;
            state <= 5'd0;
            rise  <= 5'd0;
            fall  <= 5'd0;
        end else begin
            rise <= 5'd0;
            fall <= 5'd0;
            if (ms_en) begin
                hist0 <= {hist0[6:0], s2[0]};      // 1ms마다 값을 한 칸씩 밀어 넣음
                hist1 <= {hist1[6:0], s2[1]};
                hist2 <= {hist2[6:0], s2[2]};
                hist3 <= {hist3[6:0], s2[3]};
                hist4 <= {hist4[6:0], s2[4]};
                rise  <= ~state & all1;            // 떼어져 있다가 8ms 계속 눌림 = 눌린 순간
                fall  <=  state & all0;            // 눌려 있다가 8ms 계속 뗌 = 뗀 순간
                state <= (state | all1) & ~(state & all0);
            end
        end
    end

    // ---------- BTNC: 짧게 / 길게 구분 ----------
    reg [9:0] hold_ms;           // 누르고 있는 시간 (ms)
    reg       long_done;         // 이번 누름에서 '길게'를 이미 냈음
    reg       c_tap;             // 짧게 누름 펄스

    always @(posedge clk) begin
        if (rst) begin
            hold_ms   <= 10'd0;
            long_done <= 1'b0;
            c_tap     <= 1'b0;
            c_long    <= 1'b0;
        end else begin
            c_tap  <= 1'b0;
            c_long <= 1'b0;
            if (rise[4]) begin                     // 누르기 시작: 시간 세기 시작
                hold_ms   <= 10'd0;
                long_done <= 1'b0;
            end else if (state[4] && ms_en && !long_done) begin
                if (hold_ms == LONG_MS - 1) begin  // 0.5초 동안 누름: '길게' 펄스
                    long_done <= 1'b1;
                    c_long    <= 1'b1;
                end else
                    hold_ms <= hold_ms + 10'd1;
            end
            if (fall[4] && !long_done) c_tap <= 1'b1;   // 0.5초 전에 뗌: '짧게' 펄스
        end
    end

    // ---------- BTND: 짧게 / 길게 구분 (BTNC와 같은 방식) ----------
    reg [10:0] hold_d_ms;        // 누르고 있는 시간 (ms)
    reg        long_d_done;      // 이번 누름에서 '길게'를 이미 냈음
    reg        d_tap;            // 짧게 누름 펄스

    always @(posedge clk) begin
        if (rst) begin
            hold_d_ms   <= 11'd0;
            long_d_done <= 1'b0;
            d_tap       <= 1'b0;
            d_long      <= 1'b0;
        end else begin
            d_tap  <= 1'b0;
            d_long <= 1'b0;
            if (rise[2]) begin
                hold_d_ms   <= 11'd0;
                long_d_done <= 1'b0;
            end else if (state[2] && ms_en && !long_d_done) begin
                if (hold_d_ms == LONG_D_MS - 1) begin   // 1초 동안 누름: 모드 전환 펄스
                    long_d_done <= 1'b1;
                    d_long      <= 1'b1;
                end else
                    hold_d_ms <= hold_d_ms + 11'd1;
            end
            if (fall[2] && !long_d_done) d_tap <= 1'b1;  // 1초 전에 뗌: 다음 트랙
        end
    end

    assign press    = {c_tap, rise[3], d_tap, rise[1:0]};   // C·D는 뗄 때, U·L·R은 누를 때
    assign any_down = (|s2) | (|state);
endmodule
