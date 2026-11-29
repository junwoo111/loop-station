`timescale 1ns / 1ps
// =============================================================
// 모듈 : pad_ctrl
// 기능 : 피에조 패드 4개 (Pmod JA1~JA4)를 받아서 바로 소리를 낸다. 피에조 모드 전용.
// 위치 : drum_top 안에 1개, 안에 pad_in 4개 (패드마다 1개)
// -------------------------------------------------------------
//   패드와 소리 (고정):
//     bank = 0 (bd, Sd, CH, OH 중 하나를 고른 상태) : 패드 1~4 = 킥, 스네어, 닫힌 하이햇, 열린 하이햇
//     bank = 1 (r1~r4 중 하나를 고른 상태)          : 패드 1~4 = 녹음한 소리 r1, r2, r3, r4
//       (r1, r2는 4초 루프라서 치면 루프가 시작되고, 재생 중에는 다시 쳐도 무시된다. r3, r4는 녹음이 없어 소리 없음)
//   enable = 1 (피에조 모드이고 녹음 모드가 아님)일 때만 소리를 낸다.
//   재생 중이면 drum_top이 pad_trig를 보고 그 소리를 악보의 가까운 칸에 기록한다.
//
//   any_hit  : 타격 펄스. enable과 상관없이 나온다. (지금은 쓰지 않음. 예전에는 녹음 대기를 다시 시작시켰는데,
//              큰 소리에 패드가 같이 떨려서 녹음이 시작되지 않는 문제가 있어 뺐다.)
//   flash    : 트랙마다 소리를 낸 뒤 FLASH_MS 동안 1 (VGA 화면 표시)
//   raw_seen : 패드마다 입력 핀이 1이었던 적이 최근 SEEN_MS 안에 있으면 1 (LED 진단용).
//              10ns짜리 펄스도 잡는다. 회로를 안 꽂은 핀은 풀업 때문에 계속 1이다.
//   hit_seen : 패드마다 타격으로 인정된 적이 최근 SEEN_MS 안에 있으면 1 (LED 진단용)
// =============================================================
module pad_ctrl #(
    parameter MIN_HI   = 1000,     // 입력이 1로 이어져야 하는 클럭 수 (10µs)
    parameter LOCK_MS  = 30,       // 친 뒤 다시 받지 않는 시간 (ms)
    parameter REARM_MS = 5,        // 다시 받기 전에 0이 이어져야 하는 시간 (ms)
    parameter FLASH_MS = 120,      // VGA 화면에서 노랗게 표시하는 시간 (ms)
    parameter SEEN_MS  = 100       // 진단 LED를 켜 두는 시간 (ms)
)(
    input  wire       clk,         // 100MHz 시스템 클럭
    input  wire       rst,         // 동기 리셋
    input  wire       ms_en,       // 1kHz enable
    input  wire [3:0] pad_raw,     // 패드 입력 4개 (LM393 출력, JA1~JA4, 비동기)
    input  wire       bank,        // 0 = 합성음 4개, 1 = 녹음 트랙 r1~r4 (고른 트랙의 sel_trk[2])
    input  wire       enable,      // 1이면 소리를 냄 (피에조 모드 && 녹음 모드 아님)
    output reg  [7:0] pad_trig,    // 트랙별 '쳐라' 펄스 {r4, r3, r2, r1, OH, CH, SD, BD} (1클럭)
    output reg        any_hit,     // 어느 패드든 타격이 있었음 (지금은 쓰지 않음)
    output wire [7:0] flash,       // 트랙별 화면 강조 (grid_draw로)
    output wire [3:0] raw_seen,    // 패드별 입력 신호 표시 (LED 진단)
    output wire [3:0] hit_seen     // 패드별 타격 인정 표시 (LED 진단)
);
    // ---------- 패드마다 입력 처리 (잡음 무시, 떨림을 한 번으로) ----------
    wire [3:0] hit;                // 패드별 타격 펄스 (pad_in 출력)
    genvar g;
    generate
        for (g = 0; g < 4; g = g + 1) begin : g_pad
            pad_in #(.MIN_HI(MIN_HI), .LOCK_MS(LOCK_MS), .REARM_MS(REARM_MS)) u_pad (
                .clk(clk), .rst(rst), .ms_en(ms_en), .pad_raw(pad_raw[g]), .hit(hit[g])
            );
        end
    endgenerate

    // 패드 k -> 트랙 k (bank 0) 또는 트랙 4+k (bank 1)
    wire [7:0] tmask = bank ? {hit, 4'd0} : {4'd0, hit};

    // ---------- 소리와 화면 표시 ----------
    reg [6:0] fl_cnt [0:7];        // 트랙별 화면 강조 남은 시간 (ms)
    integer   m;

    always @(posedge clk) begin
        if (rst) begin
            pad_trig <= 8'd0;
            any_hit  <= 1'b0;
            for (m = 0; m < 8; m = m + 1)
                fl_cnt[m] <= 7'd0;
        end else begin
            pad_trig <= enable ? tmask : 8'd0;      // 피에조 모드일 때만 소리
            any_hit  <= |hit;                       // 모드와 상관없이 타격 알림
            for (m = 0; m < 8; m = m + 1) begin
                if (enable && tmask[m])
                    fl_cnt[m] <= FLASH_MS;          // 친 트랙: 0.12초 동안 노랗게
                else if (ms_en && fl_cnt[m] != 7'd0)
                    fl_cnt[m] <= fl_cnt[m] - 7'd1;
            end
        end
    end

    generate
        for (g = 0; g < 8; g = g + 1) begin : g_fl
            assign flash[g] = (fl_cnt[g] != 7'd0);
        end
    endgenerate

    // ---------- LED 진단: 입력 핀 상태와 인정된 타격을 SEEN_MS 동안 늘려서 보여줌 ----------
    reg [3:0] r1, r2;                   // 진단용 2단 동기화 (pad_in과 별도)
    reg [6:0] raw_cnt [0:3];            // 패드별 '입력 신호' 표시 남은 시간 (ms)
    reg [6:0] hit_cnt [0:3];            // 패드별 '타격 인정' 표시 남은 시간 (ms)

    always @(posedge clk) begin
        r1 <= pad_raw;
        r2 <= r1;
        if (rst) begin
            for (m = 0; m < 4; m = m + 1) begin
                raw_cnt[m] <= 7'd0;
                hit_cnt[m] <= 7'd0;
            end
        end else begin
            for (m = 0; m < 4; m = m + 1) begin
                if (r2[m])
                    raw_cnt[m] <= SEEN_MS;          // 핀이 1인 동안 계속 100ms로 채움 (짧은 펄스도 보이게)
                else if (ms_en && raw_cnt[m] != 7'd0)
                    raw_cnt[m] <= raw_cnt[m] - 7'd1;
                if (hit[m])
                    hit_cnt[m] <= SEEN_MS;          // 타격 인정: 100ms 동안 켬
                else if (ms_en && hit_cnt[m] != 7'd0)
                    hit_cnt[m] <= hit_cnt[m] - 7'd1;
            end
        end
    end

    generate
        for (g = 0; g < 4; g = g + 1) begin : g_seen
            assign raw_seen[g] = (raw_cnt[g] != 7'd0);
            assign hit_seen[g] = (hit_cnt[g] != 7'd0);
        end
    endgenerate
endmodule
