`timescale 1ns / 1ps
// =============================================================
// 모듈 : mic_pdm
// 기능 : 보드 마이크(ADMP421)의 1비트 신호(PDM)를 16비트 소리 숫자로 바꾼다.
// 위치 : drum_top 안에 1개 (마이크 핀 -> mic_pdm -> rec_ctrl(소리 크기, 녹음 시작)과 sampler(녹음))
// -------------------------------------------------------------
//   마이크는 FPGA가 주는 클럭(M_CLK)마다 0 또는 1을 하나씩 보낸다(PDM).
//   1의 비율이 그 순간의 소리 값이다. 조용하면 0과 1이 반반이다.
//
//   1) M_CLK 만들기: 100MHz / PDM_DIV = 2.5MHz. 카운터로 만든 출력 신호일 뿐이고,
//      이 모듈의 always 블록은 모두 시스템 클럭(clk)만 쓴다.
//   2) 비트 읽기: M_LRSEL = 0이면 마이크는 M_CLK가 0인 동안 데이터를 내보낸다.
//      그래서 M_CLK를 올리기 직전(10ns 전)에 읽은 값을 쓴다.
//   3) CIC 필터 (4단): 비트를 +1/-1로 보고 2.5MHz로 4번 누적(적분)한 뒤,
//      CIC_R개마다 한 번씩 차이를 4번 구한다(빗살). 덧셈과 뺄셈만 쓴다.
//      출력 범위는 +-CIC_R^4 (50^4 = 6,250,000 -> 24비트면 충분).
//   4) 16비트로 줄이기: >>> CIC_SHIFT. 마이크 최대 입력이 약 +-24,414가 된다.
//   5) DC 제거: 평균값을 천천히 따라가서 빼 준다 (약 8Hz 아래를 걸러냄).
//
//   출력: mic_en이 1인 클럭에 mic가 새 값 (1초에 50,000번)
// =============================================================
module mic_pdm #(
    parameter PDM_DIV   = 40,     // 100MHz / 40 = 2.5MHz (마이크 클럭)
    parameter CIC_R     = 50,     // 2.5MHz / 50 = 50kHz (출력 샘플률)
    parameter CIC_SHIFT = 8       // 6,250,000 / 256 = 24,414 (16비트 안에 들어가게)
)(
    input  wire               clk,       // 100MHz 시스템 클럭
    input  wire               rst,       // 동기 리셋
    input  wire               m_data,    // 마이크 데이터 (M_DATA 핀, 1비트 PDM)
    output reg                m_clk,     // 마이크 클럭 2.5MHz (M_CLK 핀)
    output wire               m_lrsel,   // 0 = 클럭이 0인 동안 데이터 출력 (M_LRSEL 핀)
    output reg  signed [15:0] mic,       // 소리 값 -32767 ~ 32767 (16비트)
    output reg                mic_en     // 1클럭 펄스: mic에 새 값 (50kHz)
);
    localparam HALF = PDM_DIV / 2;       // M_CLK 반 주기 (클럭 수)

    assign m_lrsel = 1'b0;

    // ---------- 마이크 클럭과 비트 읽는 시점 ----------
    reg [7:0] cnt;                // 0 ~ PDM_DIV-1 반복 카운터
    reg       d1, d2;             // 2단 동기화
    reg       pdm_en;             // 1이면 이번 클럭의 d2가 새 비트

    always @(posedge clk) begin
        d1 <= m_data;
        d2 <= d1;
        if (rst) begin
            cnt    <= 8'd0;
            m_clk  <= 1'b0;
            pdm_en <= 1'b0;
        end else begin
            cnt    <= (cnt == PDM_DIV - 1) ? 8'd0 : cnt + 8'd1;
            m_clk  <= (cnt >= HALF - 1) && (cnt != PDM_DIV - 1);   // cnt가 HALF ~ DIV-1인 동안 1
            pdm_en <= (cnt == HALF - 1);                            // M_CLK가 올라가는 클럭
        end
    end

    // ---------- CIC 필터 ----------
    wire signed [23:0] x = d2 ? 24'sd1 : -24'sd1;      // 비트 1 -> +1, 0 -> -1

    reg signed [23:0] i1, i2, i3, i4;      // 적분기 (2.5MHz)
    reg signed [23:0] cd;                  // CIC_R개마다 꺼낸 값
    reg signed [23:0] z1, z2, z3, z4;      // 빗살 단의 지난 값
    reg signed [23:0] c1, c2, c3, c4;      // 빗살 단 (50kHz)
    reg        [7:0]  dec;                 // 비트 개수 세기 0 ~ CIC_R-1 (줄이기)
    reg        [4:0]  cst;                 // 빗살 4단을 한 클럭에 한 단씩 진행

    always @(posedge clk) begin
        if (rst) begin
            i1 <= 24'sd0; i2 <= 24'sd0; i3 <= 24'sd0; i4 <= 24'sd0;
            cd <= 24'sd0;
            z1 <= 24'sd0; z2 <= 24'sd0; z3 <= 24'sd0; z4 <= 24'sd0;
            c1 <= 24'sd0; c2 <= 24'sd0; c3 <= 24'sd0; c4 <= 24'sd0;
            dec <= 8'd0;
            cst <= 5'd0;
        end else begin
            cst <= {cst[3:0], 1'b0};       // 빗살 단계 표시를 한 칸씩 밀기
            if (pdm_en) begin              // 새 비트마다 (2.5MHz):
                i1 <= i1 + x;              // 넘쳐도 그대로 둔다 (빗살 단에서 상쇄됨)
                i2 <= i2 + i1;
                i3 <= i3 + i2;
                i4 <= i4 + i3;
                if (dec == CIC_R - 1) begin    // 50비트마다 한 번 값을 꺼냄 (50kHz)
                    dec    <= 8'd0;
                    cd     <= i4;
                    cst[0] <= 1'b1;            // 빗살 단 시작
                end else begin
                    dec <= dec + 8'd1;
                end
            end
            if (cst[0]) begin c1 <= cd - z1; z1 <= cd; end     // 빗살 1단: 지난 값과의 차이
            if (cst[1]) begin c2 <= c1 - z2; z2 <= c1; end     // 빗살 2단
            if (cst[2]) begin c3 <= c2 - z3; z3 <= c2; end     // 빗살 3단
            if (cst[3]) begin c4 <= c3 - z4; z4 <= c3; end     // 빗살 4단 -> c4가 필터 출력
        end
    end

    // ---------- 16비트로 줄이고 DC 제거 ----------
    wire signed [23:0] raw = c4 >>> CIC_SHIFT;     // 필터 출력을 16비트 범위로
    reg  signed [27:0] dc;                         // 평균값 x 1024
    wire signed [27:0] ac  = raw - (dc >>> 10);    // 평균을 뺀 값

    always @(posedge clk) begin
        if (rst) begin
            dc     <= 28'sd0;
            mic    <= 16'sd0;
            mic_en <= 1'b0;
        end else begin
            mic_en <= cst[4];                      // 빗살 4단이 끝난 다음 클럭에 새 값 알림
            if (cst[4]) begin
                dc <= dc + ac;                     // 평균을 천천히 따라감 (1/1024씩)
                if      (ac >  28'sd32767) mic <=  16'sd32767;   // 범위를 넘으면 끝에서 자름
                else if (ac < -28'sd32767) mic <= -16'sd32767;
                else                       mic <= ac[15:0];
            end
        end
    end
endmodule
