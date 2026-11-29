`timescale 1ns / 1ps
// =============================================================
// 모듈 : sampler
// 기능 : 마이크 소리를 녹음 트랙 r1, r2에 4초씩 블록 RAM에 저장하고, 치면 재생한다 (루프 트랙).
//        r3, r4는 쓰지 않는다 (메모리를 r1, r2에 몰아줌. 녹음되지 않고 쳐도 소리 없음).
// 위치 : drum_top 안에 1개 (mic_pdm -> 녹음, rec_ctrl -> 시작/지우기, 시퀀서/패드 trig -> 재생 -> mixer)
// -------------------------------------------------------------
//   길이와 음질
//   - r1, r2 : 각각 LOOP_LEN개 = 4초. 메모리를 아끼려고 25kHz로 저장한다
//              (마이크 샘플 2개의 평균을 1개로 저장하고, 재생할 때 한 값을 2번씩 내보냄).
//              피아노·기타 리프를 통째로 녹음해서 반복시키는 용도.
//
//   녹음
//   - 마이크 소리는 항상 512샘플(약 10ms)짜리 지연 메모리를 지나간다.
//     rec_start가 오면 지연된 소리를 저장하므로, 소리가 기준을 넘기
//     조금 전(약 2ms)부터 담긴다. 첫 음의 앞부분이 잘리지 않는다.
//   - 마지막 256개는 점점 작게 해서(페이드아웃) 끝에서 '틱' 소리가 나지 않게 한다.
//   - 저장한 소리의 최댓값(peak)을 보고 재생 배율을 정한다. 작게 녹음된 소리도
//     재생할 때는 최댓값이 12비트 범위의 절반 이상이 되도록 2배씩 키운다.
//   - r3, r4로 녹음 시작이 오면(drum_top에서 막아 두지만) 저장하지 않고 바로 rec_done을 낸다.
//
//   재생
//   - 트랙마다 재생기가 2개(A, B) 있고, trig가 올 때마다 번갈아 쓴다.
//     새로 친 소리는 쉬고 있던 재생기가 처음부터 읽고, 아직 나고 있던 앞 소리는
//     256샘플(약 5ms) 동안 0까지 줄인 뒤 멈춘다 ('툭' 소리 방지).
//   - 루프 규칙: 재생 중에 다시 쳐도 무시하고 끝까지 재생한다. 끝나기 LOOP_MARGIN(0.1초)
//     전부터는 다시 치면 처음부터 시작한다. 그래서 1번 칸에만 켜 두면
//     4초가 정확히 n마디인 BPM(60 = 1마디, 120 = 2마디, 180 = 3마디)에서 이음새 없이 반복된다.
//   - 재생/정지가 바뀌면(loop_cut) r1, r2 소리를 줄여서 멈춘다. 재생을 누르면 1번 칸에서 바로
//     새로 시작하고, 정지를 누르면 루프도 같이 멈춘다.
//   - sample_en마다 재생기를 차례로 읽어서 더한다 (RAM 읽기 포트 하나를 나눠 씀).
//     14클럭 안에 끝나므로 다음 sample_en(2,000클럭 뒤)까지 여유가 많다.
//   - wav = 합의 50%. 녹음한 소리는 BPM과 상관없이 항상 같은 속도로 읽는다.
//
//   메모리 (16비트, 주소 = 트랙 시작 주소 + 위치)
//     r1 : 0 ~ LOOP_LEN-1,   r2 : LOOP_LEN ~ 2 x LOOP_LEN-1
//     합계 200,000개 x 16비트 = 3.2Mbit (블록 RAM, 칩 전체 4.86Mbit)
// =============================================================
module sampler #(
    parameter LOOP_LEN    = 100000,    // r1, r2 녹음 길이 (25kHz 샘플). 100,000 = 4초, 최대 131,071
    parameter LOOP_MARGIN = 2500       // 끝나기 이만큼(25kHz 샘플, 2,500 = 0.1초) 전부터 다시 칠 수 있음
)(
    input  wire               clk,         // 100MHz 시스템 클럭
    input  wire               rst,         // 동기 리셋
    input  wire               sample_en,   // 50kHz 샘플 펄스 (재생)
    input  wire signed [15:0] mic,         // 마이크 소리 값 (mic_pdm)
    input  wire               mic_en,      // mic에 새 값 (50kHz 펄스, 녹음)
    input  wire               rec_start,   // 녹음 시작 (1클럭)
    input  wire [1:0]         rec_slot,    // 녹음할 트랙 0, 1 (= r1, r2)
    output reg                rec_done,    // 녹음 끝 (1클럭)
    input  wire               erase,       // 녹음 지우기 (1클럭)
    input  wire [1:0]         erase_slot,  // 지울 트랙
    input  wire [3:0]         trig,        // 트랙별 '쳐라' 펄스 (r3, r4는 무시됨)
    input  wire               loop_cut,    // 재생/정지가 바뀜 (1클럭): r1, r2 소리를 줄여서 멈춤
    output reg  [3:0]         has_smp,     // 트랙에 녹음한 소리가 있음 (r3, r4는 항상 0)
    output reg  signed [12:0] wav          // 녹음 트랙 소리의 합 -> mixer
);
    localparam [16:0] LLEN    = LOOP_LEN;                 // 트랙 길이
    localparam [16:0] LCUT    = LOOP_LEN - LOOP_MARGIN;   // 이 위치부터는 다시 치면 처음부터
    localparam [17:0] B1      = LOOP_LEN;                 // r2 시작 주소
    localparam        MEM_LEN = 2 * LOOP_LEN;             // 메모리 전체 크기

    // ---------- 지연 메모리 (512샘플) ----------
    reg [15:0] dly_mem [0:511];            // 최근 512샘플을 돌려 쓰는 메모리
    reg [8:0]  dly_wp;                     // 쓰는 위치 (한 바퀴 = 512샘플)
    reg [15:0] dly_q;                      // 512샘플 전의 마이크 값
    reg        dly_v;                      // 1이면 dly_q가 새 값 (mic_en 다음 클럭)
    integer    n;

    initial begin
        for (n = 0; n < 512; n = n + 1)
            dly_mem[n] = 16'd0;
    end

    always @(posedge clk) begin
        if (mic_en) begin
            dly_q           <= dly_mem[dly_wp];    // 덮어쓰기 전의 값을 읽음
            dly_mem[dly_wp] <= mic;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            dly_wp <= 9'd0;
            dly_v  <= 1'b0;
        end else begin
            dly_v <= mic_en;
            if (mic_en) dly_wp <= dly_wp + 9'd1;
        end
    end

    // ---------- 소리 메모리 (쓰기 포트 1개, 읽기 포트 1개) ----------
    reg [15:0] mem [0:MEM_LEN-1];          // 주소 = 트랙 시작 주소(r1 0, r2 B1) + 위치
    reg        w_en;                       // 1이면 이번 클럭에 저장
    reg [17:0] w_addr;                     // 저장할 주소
    reg [15:0] w_data;                     // 저장할 값
    reg [17:0] r_addr;                     // 읽을 주소
    reg [15:0] r_q;                        // 읽은 값 (1클럭 뒤)

    always @(posedge clk) begin
        if (w_en) mem[w_addr] <= w_data;   // 쓰기 포트 (녹음)
    end

    always @(posedge clk) begin
        r_q <= mem[r_addr];                // 읽기 포트 (재생)
    end

    // ---------- 녹음 ----------
    // 최댓값 -> 재생 배율 (2^g배). 최댓값 x 2^g 가 16,384 ~ 32,767이 되게 한다
    function [3:0] gain_of;
        input [14:0] p;
        begin
            if      (p[14]) gain_of = 4'd0;
            else if (p[13]) gain_of = 4'd1;
            else if (p[12]) gain_of = 4'd2;
            else if (p[11]) gain_of = 4'd3;
            else if (p[10]) gain_of = 4'd4;
            else if (p[9])  gain_of = 4'd5;
            else if (p[8])  gain_of = 4'd6;
            else if (p[7])  gain_of = 4'd7;
            else            gain_of = 4'd8;
        end
    endfunction

    reg        rec_on;                     // 녹음 중
    reg [16:0] widx;                       // 지금 저장하는 위치 0 ~ LOOP_LEN-1
    reg        wslot;                      // 녹음 중인 트랙 (0 = r1, 1 = r2)
    reg        dsel;                       // 0 = 첫 샘플을 기억할 차례, 1 = 평균을 저장할 차례
    reg [15:0] dprev;                      // 기억해 둔 첫 샘플
    reg [14:0] peak;                       // 이번 녹음의 최댓값 |소리|
    reg [3:0]  gain0, gain1;               // 트랙별 재생 배율 (2^g배)
    reg [2:0]  fin;                        // 녹음 끝난 뒤 마무리 단계 (한 칸씩 밀림)
    reg [1:0]  prev;                       // 녹음 직후 한 번 들려주기 (r1, r2)

    wire [16:0] left  = LLEN - 17'd1 - widx;                              // 남은 개수
    wire [8:0]  fgain = (left < 17'd256) ? {1'b0, left[7:0]} : 9'd256;    // 256 = 1배
    wire signed [16:0] dsum = $signed(dprev) + $signed(dly_q);            // 샘플 2개의 합
    wire signed [15:0] din  = $signed(dsum[16:1]);                        // 평균 (25kHz로 줄임)
    wire signed [25:0] fprod = din * $signed({1'b0, fgain});              // 저장할 소리 x 페이드아웃 배율
    wire [14:0] w_mag = w_data[15] ? (~w_data[14:0] + 15'd1) : w_data[14:0];   // |저장값| (최댓값 찾기)

    always @(posedge clk) begin
        if (rst) begin
            rec_on   <= 1'b0;
            widx     <= 17'd0;
            wslot    <= 1'b0;
            dsel     <= 1'b0;
            dprev    <= 16'd0;
            peak     <= 15'd0;
            gain0    <= 4'd0;
            gain1    <= 4'd0;
            fin      <= 3'd0;
            prev     <= 2'd0;
            has_smp  <= 4'd0;
            rec_done <= 1'b0;
            w_en     <= 1'b0;
            w_addr   <= 18'd0;
            w_data   <= 16'd0;
        end else begin
            w_en     <= 1'b0;
            rec_done <= 1'b0;
            prev     <= 2'd0;
            fin      <= {fin[1:0], 1'b0};

            if (rec_start && rec_slot[1]) begin        // r3, r4: 녹음하지 않고 바로 끝냄
                rec_done <= 1'b1;
            end else if (rec_start) begin              // 녹음 시작: 처음 위치부터
                rec_on               <= 1'b1;
                widx                 <= 17'd0;
                wslot                <= rec_slot[0];
                dsel                 <= 1'b0;
                peak                 <= 15'd0;
                has_smp[rec_slot[0]] <= 1'b0;
            end else if (rec_on && dly_v) begin        // 샘플마다:
                if (!dsel) begin                       // 첫 샘플은 기억만 해 둠
                    dprev <= dly_q;
                    dsel  <= 1'b1;
                end else begin                         // 두 샘플의 평균을 한 칸 저장
                    dsel   <= 1'b0;
                    w_en   <= 1'b1;
                    w_addr <= (wslot ? B1 : 18'd0) + {1'b0, widx};
                    w_data <= fprod[23:8];             // x fgain / 256
                    if (widx == LLEN - 17'd1) begin
                        rec_on <= 1'b0;
                        fin[0] <= 1'b1;
                    end else
                        widx <= widx + 17'd1;
                end
            end

            if (w_en && w_mag > peak) peak <= w_mag;   // 저장하면서 최댓값을 기억

            if (fin[1]) begin                          // 마지막 샘플까지 저장한 뒤
                if (wslot) gain1 <= gain_of(peak);
                else       gain0 <= gain_of(peak);
                has_smp[wslot] <= 1'b1;
                prev[wslot]    <= 1'b1;
                rec_done       <= 1'b1;
            end

            if (erase && !erase_slot[1])
                has_smp[erase_slot[0]] <= 1'b0;        // 지우기: '소리 없음'으로만 표시 (RAM은 그대로)
        end
    end

    // ---------- 재생 ----------
    //   재생기 v (0~3): 트랙 = v[1] (0 = r1, 1 = r2), A/B = v[0]
    //   sample_en마다 재생기 4개를 한 클럭씩 엇갈려 처리한다 (재생기 v 기준):
    //     ph = v   : RAM에 주소를 보냄
    //     ph = v+1 : RAM이 값을 읽음 (r_q)
    //     ph = v+2 : 한 번 더 받아 둠 (r_q2)
    //     ph = v+3 : 배율을 곱해 12비트로 만듦 (v_reg)
    //     ph = v+4 : 줄이는 중이면 fade/256을 곱함 (v_fd)
    //     ph = v+5 : 합에 더하고, 2샘플에 한 번 읽는 위치를 옮김 (25kHz)
    //     ph = 9   : 합의 50%를 내보냄
    reg [16:0] pos  [0:3];                 // 재생기별 읽는 위치
    reg [7:0]  fade [0:3];                 // 0 = 줄이지 않음, 255~1 = 줄이는 중
    reg [3:0]  act;                        // 재생기별 소리를 내는 중
    reg [1:0]  cur;                        // 트랙마다 지금 쓰는 재생기 (0 = A, 1 = B)
    reg [3:0]  ph;                         // 샘플 안의 처리 단계 0~9
    reg        run;                        // 1이면 이번 샘플을 처리하는 중
    reg        hp;                         // 샘플마다 0/1을 오감: hp=1인 샘플에만 위치를 옮김 (25kHz)
    reg [15:0] r_q2;                       // RAM에서 읽은 값 (한 번 더 받아 둠)
    reg signed [11:0] v_reg;               // 배율을 곱한 값
    reg               v_on;                // v_reg의 재생기가 소리를 내는 중
    reg        [7:0]  v_fade;              // v_reg의 재생기 fade 값
    reg signed [11:0] v_fd;                // fade까지 곱한 값
    reg               v_on2;               // v_fd의 재생기가 소리를 내는 중
    reg signed [15:0] acc;                 // 재생기 4개의 합

    wire [3:0] ph3 = ph - 4'd3;
    wire [3:0] ph4 = ph - 4'd4;
    wire [3:0] ph5 = ph - 4'd5;
    wire [1:0] va  = ph[1:0];               // 주소를 보낼 재생기 (ph 0~3)
    wire [1:0] vn  = ph3[1:0];              // 배율을 곱할 재생기 (ph 3~6)
    wire [1:0] vc  = ph5[1:0];              // 합에 더할 재생기 (ph 5~8)

    wire [3:0] gn = vn[1] ? gain1 : gain0;  // 그 재생기 트랙의 배율

    // 저장값 x 2^g 를 16으로 나눠 12비트로 (넘치면 최댓값에서 자름)
    wire signed [23:0] sh  = $signed({{8{r_q2[15]}}, r_q2}) <<< gn;
    wire signed [19:0] val = $signed(sh[23:4]);
    wire signed [11:0] v12 = (val >  20'sd2047) ?  12'sd2047 :
                             (val < -20'sd2048) ? -12'sd2048 : $signed(val[11:0]);

    // fade: 255~1이면 x fade/256, 0이면 그대로
    wire signed [20:0] fprod2 = v_reg * $signed({1'b0, v_fade});
    wire signed [11:0] v_fdw  = (v_fade == 8'd0) ? v_reg : $signed(fprod2[19:8]);

    wire last_c = hp && (pos[vc] == LLEN - 17'd1);   // 마지막 값까지 다 읽음

    // 트랙 t: 지금 재생기가 소리를 내는 중이고 끝나기 0.1초 전보다 앞이면 다시 치지 않는다
    wire busy0 = act[{1'b0, cur[0]}] && (fade[{1'b0, cur[0]}] == 8'd0) && (pos[{1'b0, cur[0]}] < LCUT);
    wire busy1 = act[{1'b1, cur[1]}] && (fade[{1'b1, cur[1]}] == 8'd0) && (pos[{1'b1, cur[1]}] < LCUT);
    wire [1:0] start = {(trig[1] && has_smp[1] && !busy1) || prev[1],     // 이번 클럭에 처음부터 시작할 트랙
                        (trig[0] && has_smp[0] && !busy0) || prev[0]};

    wire signed [15:0] half = acc >>> 1;       // 합의 50%
    integer k;

    always @(posedge clk) begin
        r_q2 <= r_q;
    end

    always @(posedge clk) begin
        if (rst) begin
            for (k = 0; k < 4; k = k + 1) begin
                pos[k]  <= 17'd0;
                fade[k] <= 8'd0;
            end
            act    <= 4'd0;
            cur    <= 2'd0;
            ph     <= 4'd0;
            run    <= 1'b0;
            hp     <= 1'b0;
            v_reg  <= 12'sd0;
            v_on   <= 1'b0;
            v_fade <= 8'd0;
            v_fd   <= 12'sd0;
            v_on2  <= 1'b0;
            acc    <= 16'sd0;
            wav    <= 13'sd0;
            r_addr <= 18'd0;
        end else begin
            if (sample_en) begin                       // 새 샘플: 처리 시작, 합을 0으로
                run <= 1'b1;
                ph  <= 4'd0;
                acc <= 16'sd0;
                hp  <= ~hp;
            end else if (run) begin
                ph <= ph + 4'd1;
                if (ph <= 4'd3)                        // 재생기 va의 읽을 주소를 RAM에 보냄
                    r_addr <= (va[1] ? B1 : 18'd0) + {1'b0, pos[va]};
                if (ph >= 4'd3 && ph <= 4'd6) begin    // 재생기 vn: 배율 곱하기
                    v_reg  <= v12;
                    v_on   <= act[vn];
                    v_fade <= fade[vn];
                end
                if (ph >= 4'd4 && ph <= 4'd7) begin    // fade 곱하기
                    v_fd  <= v_fdw;
                    v_on2 <= v_on;
                end
                if (ph >= 4'd5 && ph <= 4'd8 && v_on2) begin   // 재생기 vc: 합에 더하고 다음 위치로
                    acc <= acc + v_fd;
                    if (last_c || fade[vc] == 8'd1) begin   // 끝까지 읽었거나 다 줄었으면 멈춤
                        act[vc]  <= 1'b0;
                        fade[vc] <= 8'd0;
                    end else begin
                        if (hp) pos[vc] <= pos[vc] + 17'd1;
                        if (fade[vc] != 8'd0) fade[vc] <= fade[vc] - 8'd1;
                    end
                end
                if (ph == 4'd9) begin
                    if      (half >  16'sd4095) wav <=  13'sd4095;   // 50%, 13비트에서 자름
                    else if (half < -16'sd4096) wav <= -13'sd4096;
                    else                        wav <= half[12:0];
                    run <= 1'b0;
                end
            end

            // 트리거(또는 녹음 직후 미리듣기): 다른 재생기로 처음부터, 앞 소리는 줄이기 시작
            //   재생 중이면(busy) 시퀀서·패드 트리거를 무시한다 (루프 규칙)
            for (k = 0; k < 2; k = k + 1) begin
                if (start[k]) begin
                    cur[k]                 <= ~cur[k];
                    act[{k[0], ~cur[k]}]   <= 1'b1;
                    pos[{k[0], ~cur[k]}]   <= 17'd0;
                    fade[{k[0], ~cur[k]}]  <= 8'd0;
                    if (act[{k[0], cur[k]}] && fade[{k[0], cur[k]}] == 8'd0)
                        fade[{k[0], cur[k]}] <= 8'd255;
                end
            end
            // 녹음을 시작하거나 지우면 그 트랙의 소리를, 재생/정지가 바뀌면 r1, r2 소리를 줄여서 멈춤
            for (k = 0; k < 4; k = k + 1) begin
                if (act[k] && fade[k] == 8'd0 && !start[k / 2] &&
                    (loop_cut ||
                     (rec_start && !rec_slot[1] && rec_slot[0] == k[1]) ||
                     (erase && !erase_slot[1] && erase_slot[0] == k[1])))
                    fade[k] <= 8'd255;
            end
        end
    end
endmodule
