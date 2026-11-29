`timescale 1ns / 1ps
// =============================================================
// 모듈 : step_seq
// 기능 : BPM에 맞춰 1~16번 칸을 차례로 넘기고, 칸에 도착할 때마다
//        악보에 1이 찍힌 트랙으로 '쳐라' 펄스(trig)를 보낸다. (시퀀서)
// 위치 : drum_top 안에 1개 (pattern_mem -> step_seq -> 음원들)
// -------------------------------------------------------------
//   나눗셈기 대신 누산기를 쓴다: 매 클럭 acc에 BPM을 더하고, STEP_T(15억)를 넘을 때마다
//   다음 칸으로 넘어간다. 그래서 칸 간격 = STEP_T / BPM 클럭이고 오차가 쌓이지 않는다.
//   (120 BPM이면 1,500,000,000 / 120 = 12,500,000클럭 = 0.125초 = 16분음표 하나)
//   재생을 누르면 acc = STEP_T에서 시작하므로 바로 1번 칸부터 친다.
//
//   half     : 지금 칸의 절반이 지났으면 1 (패드를 지금 칸과 다음 칸 중 어디에 기록할지 정함)
//   skip_set : 다음 칸에서 이 트랙은 치지 않는다 (패드로 방금 친 소리가 두 번 울리지 않게)
// =============================================================
module step_seq #(
    parameter [31:0] STEP_T = 32'd1500000000     // 100MHz x 60초 / 4 (16분음표 길이 x BPM)
)(
    input  wire       clk,        // 100MHz 시스템 클럭
    input  wire       rst,        // 동기 리셋
    input  wire       playing,    // 1 = 재생 중 (0이면 처음 상태로 대기)
    input  wire [7:0] bpm,        // 빠르기 60 ~ 200
    input  wire [7:0] col_bits,   // 현재 칸의 {r4, r3, r2, r1, OH, CH, SD, BD} (pattern_mem)
    input  wire [7:0] skip_set,   // 다음 칸에서 건너뛸 트랙
    output reg  [3:0] step,       // 지금 칸 0~15 (= 1~16번 칸)
    output reg        step_en,    // 칸이 넘어갈 때 1클럭 펄스
    output wire       half,       // 지금 칸의 뒤쪽 절반
    output reg  [7:0] trig        // 트랙별 '쳐라' 펄스 (1클럭)
);
    reg [31:0] acc;               // 누산기 (STEP_T를 넘으면 다음 칸)
    reg        fire;              // 이번 클럭에 칸이 넘어감 (한 클럭 늦게 trig를 냄)
    reg [7:0]  skip;              // 건너뛸 트랙 기억

    assign half = (acc >= (STEP_T >> 1));

    always @(posedge clk) begin
        if (rst || !playing) begin
            acc     <= STEP_T;    // 재생을 누르면 바로 1번 칸부터 시작
            step    <= 4'd15;     // 첫 칸 넘김에서 15 -> 0 (1번 칸)
            fire    <= 1'b0;
            step_en <= 1'b0;
            trig    <= 8'd0;
            skip    <= 8'd0;
        end else begin
            if (acc >= STEP_T) begin
                acc  <= acc - STEP_T + bpm;   // 넘친 만큼은 다음 칸으로 넘겨서 오차가 쌓이지 않음
                step <= step + 4'd1;          // 다음 칸 (15 다음은 0)
                fire <= 1'b1;
            end else begin
                acc  <= acc + bpm;            // 매 클럭 BPM만큼 증가
                fire <= 1'b0;
            end
            step_en <= fire;
            trig    <= fire ? (col_bits & ~(skip | skip_set)) : 8'd0;   // 새 칸의 악보를 보고 발사
            skip    <= fire ? 8'd0 : (skip | skip_set);
        end
    end
endmodule
