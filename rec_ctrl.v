`timescale 1ns / 1ps
// =============================================================
// 모듈 : rec_ctrl
// 기능 : 녹음 순서를 관리한다 (언제 녹음을 시작할지 결정). 마이크 소리 크기 LED 막대도 만든다.
// 위치 : drum_top 안에 1개 (btn_ctrl, mic_pdm -> rec_ctrl -> sampler에 녹음 시작/지우기 명령)
// -------------------------------------------------------------
//   상태 순서:
//   대기(IDLE) --BTNC 길게--> 손 떼기 기다림(WREL) --> 잠깐 쉼(HOLD, 0.3초)
//     --> 소리 기다림(LISTEN) --소리가 기준보다 큼--> 확인(PEND, 8ms)
//     --> 녹음(REC, sampler가 정해진 길이만큼 저장) --> 대기
//
//   - 버튼과 스위치는 누를 때 '딸깍' 소리가 나고 마이크가 그 소리를 듣는다.
//     그래서 버튼이 눌려 있거나 스위치가 움직이면 HOLD로 돌아가서 0.3초 쉰다.
//     소리가 먼저 들리고 8ms 안에 버튼 신호가 따라오면 그 소리도 버린다(PEND).
//   - 녹음 모드에서 BTNC를 짧게 누르면 취소, 길게 누르면 이 트랙의 녹음을 지운다.
//   - 녹음 모드에서 BTNL/BTNR은 BPM 대신 기준 크기를 한 칸씩 내리고 올린다.
//   - 10초 동안 소리가 없으면 자동으로 취소한다.
//   - 녹음은 rec_ok = 1일 때만 시작한다. drum_top이 r1이나 r2를 골랐을 때만 1로 준다 (r3, r4는 녹음 안 됨).
//
//   meter : 마이크 소리 크기를 LED 16개 막대로 (왼쪽 끝부터, 한 칸 = 3dB).
//           기준 크기 자리의 LED는 깜빡인다.
// =============================================================
module rec_ctrl #(
    parameter HOLD_MS    = 300,     // 버튼에서 손을 뗀 뒤 쉬는 시간
    parameter TIMEOUT_MS = 10000,   // 소리를 기다리는 최대 시간
    parameter DONE_MS    = 500,     // 녹음 완료 표시 시간
    parameter CONF_LEN   = 400,     // 확인 구간 (샘플, 400 = 8ms)
    parameter THR_INIT   = 4        // 처음 기준 크기 (0~15, 4 = 512)
)(
    input  wire               clk,         // 100MHz 시스템 클럭
    input  wire               rst,         // 동기 리셋
    input  wire               ms_en,       // 1kHz enable
    input  wire signed [15:0] mic,         // 마이크 소리 값 (mic_pdm)
    input  wire               mic_en,      // mic에 새 값 (50kHz 펄스)
    input  wire               c_tap,       // BTNC 짧게
    input  wire               c_long,      // BTNC 길게
    input  wire               any_down,    // 버튼이 하나라도 눌려 있음
    input  wire               sw_evt,      // 스위치가 움직임 (|toggle)
    input  wire               thr_dn,      // BTNL
    input  wire               thr_up,      // BTNR
    input  wire [1:0]         sel_trk,     // 녹음 트랙 번호 (0 = r1, 1 = r2. 2, 3 = r3, r4는 rec_ok가 막음)
    input  wire               rec_ok,      // 녹음할 수 있는 트랙(r1, r2)을 고른 상태
    input  wire               rec_done,    // sampler가 녹음을 끝냄
    output reg                rec_start,   // 녹음 시작 (1클럭)
    output reg  [1:0]         rec_slot,    // 녹음할 트랙
    output reg                erase,       // 녹음 지우기 (1클럭)
    output reg  [1:0]         erase_slot,  // 지울 트랙
    output wire               busy,        // 녹음 모드 (대기가 아님) -> LED, 7세그, 화면, 패드 끄기
    output wire               listening,   // 소리를 기다리는 중
    output wire               recording,   // 녹음 중
    output wire               done_flash,  // 방금 녹음을 끝냄
    output reg  [15:0]        meter        // 소리 크기 막대 (녹음 모드에서 LED 16개로)
);
    // 상태 번호
    localparam [2:0] S_IDLE = 3'd0, S_WREL = 3'd1, S_HOLD = 3'd2,
                     S_LISTEN = 3'd3, S_PEND = 3'd4, S_REC = 3'd5;

    // 크기 눈금: 128 x 2^(j/2), 한 칸에 3dB (마이크 최대 입력은 약 24,414)
    function [14:0] lvl;
        input [3:0] j;
        begin
            case (j)
                4'd0:    lvl = 15'd128;
                4'd1:    lvl = 15'd181;
                4'd2:    lvl = 15'd256;
                4'd3:    lvl = 15'd362;
                4'd4:    lvl = 15'd512;
                4'd5:    lvl = 15'd724;
                4'd6:    lvl = 15'd1024;
                4'd7:    lvl = 15'd1448;
                4'd8:    lvl = 15'd2048;
                4'd9:    lvl = 15'd2896;
                4'd10:   lvl = 15'd4096;
                4'd11:   lvl = 15'd5793;
                4'd12:   lvl = 15'd8192;
                4'd13:   lvl = 15'd11585;
                4'd14:   lvl = 15'd16384;
                default: lvl = 15'd23170;
            endcase
        end
    endfunction

    reg [2:0]  st;                                     // 지금 상태
    reg [9:0]  hold_cnt;                               // HOLD에서 조용히 지난 시간 (ms)
    reg [13:0] tmo_cnt;                                // LISTEN에서 기다린 시간 (ms)
    reg [9:0]  conf_cnt;                               // PEND에서 지난 샘플 수
    reg [9:0]  done_cnt;                               // 녹음 완료 표시 남은 시간 (ms)
    reg [3:0]  thr_idx;                                // 기준 크기 번호 0~15 (lvl 표의 칸)
    reg [7:0]  blink_cnt;                              // 기준 LED 깜빡임용 ms 카운터
    reg [14:0] env;                                    // 최근 소리 크기 (천천히 내려감)

    wire [14:0] mag      = mic[15] ? (~mic[14:0] + 15'd1) : mic[14:0];   // |mic|
    wire        activity = any_down | sw_evt;                            // 버튼/스위치 조작 = 딸깍 소리가 날 수 있음
    wire        over     = mic_en && rec_ok && (mag >= lvl(thr_idx));   // 소리가 기준 이상

    assign busy       = (st != S_IDLE);
    assign listening  = (st == S_LISTEN) || (st == S_PEND);
    assign recording  = (st == S_REC);
    assign done_flash = (done_cnt != 10'd0);

    always @(posedge clk) begin
        if (rst) begin
            st         <= S_IDLE;
            hold_cnt   <= 10'd0;
            tmo_cnt    <= 14'd0;
            conf_cnt   <= 10'd0;
            done_cnt   <= 10'd0;
            thr_idx    <= THR_INIT;
            blink_cnt  <= 8'd0;
            rec_start  <= 1'b0;
            rec_slot   <= 2'd0;
            erase      <= 1'b0;
            erase_slot <= 2'd0;
        end else begin
            rec_start <= 1'b0;
            erase     <= 1'b0;
            if (ms_en) begin
                blink_cnt <= blink_cnt + 8'd1;
                if (done_cnt != 10'd0) done_cnt <= done_cnt - 10'd1;
            end

            case (st)
                S_IDLE:                                     // 대기: 녹음 트랙에서 BTNC 길게 -> 녹음 모드
                    if (c_long && rec_ok) st <= S_WREL;
                S_WREL:                                     // BTNC에서 손을 뗄 때까지 기다림
                    if (!any_down) begin
                        st       <= S_HOLD;
                        hold_cnt <= 10'd0;
                    end
                S_HOLD:                                     // 0.3초 동안 조작이 없어야 다음으로
                    if (activity)
                        hold_cnt <= 10'd0;
                    else if (ms_en) begin
                        if (hold_cnt == HOLD_MS - 1) begin
                            st      <= S_LISTEN;
                            tmo_cnt <= 14'd0;
                        end else
                            hold_cnt <= hold_cnt + 10'd1;
                    end
                S_LISTEN:                                   // 기준보다 큰 소리를 기다림
                    if (activity) begin
                        st       <= S_HOLD;
                        hold_cnt <= 10'd0;
                    end else if (over) begin
                        st       <= S_PEND;
                        conf_cnt <= 10'd0;
                    end else if (ms_en) begin
                        if (tmo_cnt == TIMEOUT_MS - 1) st <= S_IDLE;   // 10초 동안 조용하면 취소
                        else                           tmo_cnt <= tmo_cnt + 14'd1;
                    end
                S_PEND:                                     // 8ms 동안 버튼 신호가 없으면 진짜 소리
                    if (activity) begin               // 버튼 딸깍 소리였음
                        st       <= S_HOLD;
                        hold_cnt <= 10'd0;
                    end else if (mic_en) begin
                        if (conf_cnt == CONF_LEN - 1) begin
                            st        <= S_REC;
                            rec_start <= 1'b1;                      // sampler에 녹음 시작 명령
                            rec_slot  <= sel_trk;
                        end else
                            conf_cnt <= conf_cnt + 10'd1;
                    end
                S_REC:                                      // sampler가 다 저장할 때까지 기다림
                    if (rec_done) begin
                        st       <= S_IDLE;
                        done_cnt <= DONE_MS;
                    end
                default:
                    st <= S_IDLE;
            endcase

            // 소리를 기다리는 동안의 버튼 조작 (녹음이 시작된 뒤에는 받지 않음)
            if (st == S_HOLD || st == S_LISTEN || st == S_PEND) begin
                if (c_tap) begin
                    st        <= S_IDLE;               // 취소
                    rec_start <= 1'b0;
                end
                if (c_long) begin
                    st         <= S_IDLE;              // 이 트랙의 녹음 지우기
                    erase      <= rec_ok;
                    erase_slot <= sel_trk;
                    rec_start  <= 1'b0;
                end
                if (thr_dn && thr_idx != 4'd0)  thr_idx <= thr_idx - 4'd1;
                if (thr_up && thr_idx != 4'd15) thr_idx <= thr_idx + 4'd1;
            end
        end
    end

    // ---------- 소리 크기 막대 ----------
    integer j;
    always @(posedge clk) begin
        if (rst) begin
            env   <= 15'd0;
            meter <= 16'd0;
        end else begin
            if (mic_en) begin
                if (mag > env)         env <= mag;                          // 커질 때는 바로
                else if (env != 15'd0) env <= env - (env >> 12) - 15'd1;    // 내려갈 때는 천천히
                for (j = 0; j < 16; j = j + 1)              // LED15부터 3dB 칸마다 하나씩, 기준 칸은 깜빡임
                    meter[15 - j] <= (env >= lvl(j)) ^ ((thr_idx == j) && blink_cnt[7]);
            end
        end
    end
endmodule
