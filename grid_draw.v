`timescale 1ns / 1ps
// =============================================================
// 모듈 : grid_draw
// 기능 : 모니터 화면(640x480)의 점마다 색을 정한다. 프레임 버퍼 없이 지금 점의 위치로 바로 계산한다.
// 위치 : drum_top 안에 1개 (vga_sync의 위치 + 악보/상태 -> grid_draw -> VGA_R/G/B 핀)
// -------------------------------------------------------------
//   화면 배치 (하드웨어 패널 테마):
//   y   0~ 47  상태 표시줄: 장비 이름 "DRUM-8", 가운데 모드 "SWITCH"(회색) / "PIEZO"(노랑),
//              오른쪽에 PLAY / STOP / REC 상자
//   y  60~111  정보 칸: TRACK(고른 트랙), STEP(지금 칸), BPM, SOUND(SYN 합성음 / REC 녹음한 소리 / --- 비어 있음)
//   y 124~199  큰 패드 16개: 고른 트랙의 16칸
//   y 214~229  칸 번호 (1, 5, 9, 13)
//   y 272~463  전체 보기: 8트랙 × 16칸 (BD SD CH OH R1 R2 R3 R4)
//              피에조 모드에서만 이름 오른쪽에 패드 번호 1~4가 나온다
//              (합성음을 고르면 BD SD CH OH 옆, r1~r4를 고르면 R1~R4 옆).
//              패드를 치면 그 트랙의 이름과 패드 번호가 잠깐 노란색이 된다.
//
//   칸 색: 흰색 = 켜짐 (전체 보기에서 다른 트랙은 회색), 거의 검정 = 꺼짐,
//          노란색 = 켜진 칸이 지금 재생 중, 중간 회색 = 꺼진 칸이 지금 재생 위치
//
//   - 큰 패드와 전체 보기는 같은 가로 격자를 쓴다 (x = 112부터 32px 간격, 칸 너비 28px)
//   - 글자는 5×7 점 글꼴을 2배(작은 글자) 또는 4배(큰 글자)로 키워서 그린다
//   - 화면 점 하나를 계산하는 데 2클럭(파이프라인 2단)이 걸리고,
//     결과는 pix_en에 맞춰 내보내서 vga_sync의 동기 신호와 시점이 맞는다
// =============================================================
module grid_draw (
    input  wire         clk,       // 100MHz 시스템 클럭
    input  wire         rst,       // 동기 리셋
    input  wire         pix_en,    // 25MHz 픽셀 enable (vga_sync)
    input  wire [9:0]   hcnt,      // 지금 점의 가로 위치 (vga_sync)
    input  wire [9:0]   vcnt,      // 지금 점의 세로 위치 (vga_sync)
    input  wire         video_on,  // 보이는 영역 (vga_sync)
    input  wire [127:0] all_bits,  // 트랙 k가 [16k+15:16k] (bit i = i+1번 칸) (pattern_mem)
    input  wire [3:0]   step,      // 지금 칸 0~15 (step_seq)
    input  wire         playing,   // 재생 중 (ui_ctrl)
    input  wire [2:0]   sel_trk,   // 고른 트랙 0~7 (ui_ctrl)
    input  wire [7:0]   bpm,       // 빠르기 (ui_ctrl)
    input  wire         rec_on,    // 녹음 모드
    input  wire [3:0]   has_smp,   // 녹음 트랙 r1~r4에 소리가 있음
    input  wire [7:0]   flash,     // 패드로 방금 친 트랙
    input  wire         pad_mode,  // 0 = 스위치 모드, 1 = 피에조 모드
    output reg  [3:0]   vga_r,     // 빨강 4비트 -> VGA_R 핀
    output reg  [3:0]   vga_g,     // 초록 4비트 -> VGA_G 핀
    output reg  [3:0]   vga_b      // 파랑 4비트 -> VGA_B 핀
);
    // ---------- 색 (12비트 RGB) ----------
    localparam [11:0] K_BG    = 12'h111,   // 바탕
                      K_BAR   = 12'h222,   // 상태 표시줄, 꺼진 칸
                      K_LINE  = 12'h444,   // 구분선, 재생 위치의 꺼진 칸
                      K_FAINT = 12'h555,   // 흐린 글자
                      K_DIM   = 12'h999,   // 이름표, 다른 트랙의 켜진 칸
                      K_STOPT = 12'hCCC,   // STOP 글자
                      K_TXT   = 12'hFFF,   // 글자, 켜진 칸
                      K_ACC   = 12'hFC0,   // 노랑: 재생 중인 칸, 고른 트랙 표시
                      K_REC   = 12'hF33;   // 빨강: REC 상자

    // ---------- 화면 배치 (픽셀) ----------
    localparam GX0    = 112;   // 칸 격자 왼쪽 끝 (16칸 × 32px)
    localparam CELL_W = 28;    // 칸 너비
    localparam PAD_Y0 = 124, PAD_Y1 = 200;     // 큰 패드
    localparam OV_Y0  = 272;                   // 전체 보기 위쪽 끝 (8줄 × 24px)
    localparam OV_H   = 18;                    // 전체 보기 칸 높이

    // ---------- 글자 코드 (0~9는 숫자) ----------
    localparam [4:0] C_A = 5'd10, C_B = 5'd11, C_C = 5'd12, C_D = 5'd13, C_H = 5'd14,
                     C_L = 5'd15, C_M = 5'd16, C_O = 5'd17, C_P = 5'd18, C_S = 5'd19,
                     C_T = 5'd20, C_Y = 5'd21, C_E = 5'd22, C_R = 5'd23, C_K = 5'd24,
                     C_N = 5'd25, C_U = 5'd26, C_DS = 5'd27, C_W = 5'd28, C_I = 5'd29,
                     C_Z = 5'd30, C_SP = 5'd31;

    // 5×7 글꼴: 7줄 × 5칸, 맨 윗줄이 [34:30]
    function [34:0] glyph;
        input [4:0] c;
        begin
            case (c)
                5'd0:  glyph = 35'b01110_10001_10011_10101_11001_10001_01110;   // 0
                5'd1:  glyph = 35'b00100_01100_00100_00100_00100_00100_01110;   // 1
                5'd2:  glyph = 35'b01110_10001_00001_00010_00100_01000_11111;   // 2
                5'd3:  glyph = 35'b11111_00010_00100_00010_00001_10001_01110;   // 3
                5'd4:  glyph = 35'b00010_00110_01010_10010_11111_00010_00010;   // 4
                5'd5:  glyph = 35'b11111_10000_11110_00001_00001_10001_01110;   // 5
                5'd6:  glyph = 35'b00110_01000_10000_11110_10001_10001_01110;   // 6
                5'd7:  glyph = 35'b11111_00001_00010_00100_01000_01000_01000;   // 7
                5'd8:  glyph = 35'b01110_10001_10001_01110_10001_10001_01110;   // 8
                5'd9:  glyph = 35'b01110_10001_10001_01111_00001_00010_01100;   // 9
                5'd10: glyph = 35'b01110_10001_10001_11111_10001_10001_10001;   // A
                5'd11: glyph = 35'b11110_10001_10001_11110_10001_10001_11110;   // B
                5'd12: glyph = 35'b01110_10001_10000_10000_10000_10001_01110;   // C
                5'd13: glyph = 35'b11110_10001_10001_10001_10001_10001_11110;   // D
                5'd14: glyph = 35'b10001_10001_10001_11111_10001_10001_10001;   // H
                5'd15: glyph = 35'b10000_10000_10000_10000_10000_10000_11111;   // L
                5'd16: glyph = 35'b10001_11011_10101_10101_10001_10001_10001;   // M
                5'd17: glyph = 35'b01110_10001_10001_10001_10001_10001_01110;   // O
                5'd18: glyph = 35'b11110_10001_10001_11110_10000_10000_10000;   // P
                5'd19: glyph = 35'b01111_10000_10000_01110_00001_00001_11110;   // S
                5'd20: glyph = 35'b11111_00100_00100_00100_00100_00100_00100;   // T
                5'd21: glyph = 35'b10001_10001_01010_00100_00100_00100_00100;   // Y
                5'd22: glyph = 35'b11111_10000_10000_11110_10000_10000_11111;   // E
                5'd23: glyph = 35'b11110_10001_10001_11110_10100_10010_10001;   // R
                5'd24: glyph = 35'b10001_10010_10100_11000_10100_10010_10001;   // K
                5'd25: glyph = 35'b10001_11001_10101_10011_10001_10001_10001;   // N
                5'd26: glyph = 35'b10001_10001_10001_10001_10001_10001_01110;   // U
                5'd27: glyph = 35'b00000_00000_00000_11111_00000_00000_00000;   // -
                5'd28: glyph = 35'b10001_10001_10001_10101_10101_10101_01010;   // W
                5'd29: glyph = 35'b01110_00100_00100_00100_00100_00100_01110;   // I
                5'd30: glyph = 35'b11111_00001_00010_00100_01000_10000_11111;   // Z
                default: glyph = 35'd0;                                          // 빈칸
            endcase
        end
    endfunction

    // 글자 c의 idx번째 점(0 = 맨 윗줄 왼쪽, idx = 줄 × 5 + 칸)
    function glyph_bit;
        input [4:0] c;
        input [5:0] idx;
        reg   [34:0] g;
        begin
            g = glyph(c);
            glyph_bit = g[34 - idx];
        end
    endfunction

    // 8비트 2진수 -> BCD 3자리 (double dabble)
    function [11:0] bin2bcd;
        input [7:0] b;
        integer k;
        reg [19:0] s;
        begin
            s = {12'd0, b};
            for (k = 0; k < 8; k = k + 1) begin
                if (s[11:8]  >= 4'd5) s[11:8]  = s[11:8]  + 4'd3;
                if (s[15:12] >= 4'd5) s[15:12] = s[15:12] + 4'd3;
                if (s[19:16] >= 4'd5) s[19:16] = s[19:16] + 4'd3;
                s = s << 1;
            end
            bin2bcd = s[19:8];
        end
    endfunction

    // 트랙 이름 BD, SD, CH, OH, R1, R2, R3, R4 의 i번째 글자
    function [4:0] name_char;
        input [2:0] r;
        input       i;
        begin
            case ({r, i})
                4'b0000: name_char = C_B;
                4'b0001: name_char = C_D;
                4'b0010: name_char = C_S;
                4'b0011: name_char = C_D;
                4'b0100: name_char = C_C;
                4'b0101: name_char = C_H;
                4'b0110: name_char = C_O;
                4'b0111: name_char = C_H;
                4'b1001: name_char = 5'd1;
                4'b1011: name_char = 5'd2;
                4'b1101: name_char = 5'd3;
                4'b1111: name_char = 5'd4;
                default: name_char = C_R;
            endcase
        end
    endfunction

    // 상태 표시줄의 장비 이름 "DRUM-8"
    function [4:0] title_char;
        input [4:0] i;
        begin
            case (i)
                5'd0:    title_char = C_D;
                5'd1:    title_char = C_R;
                5'd2:    title_char = C_U;
                5'd3:    title_char = C_M;
                5'd4:    title_char = C_DS;
                5'd5:    title_char = 5'd8;
                default: title_char = C_SP;
            endcase
        end
    endfunction

    // 상태 표시줄 가운데의 모드 이름: 스위치 모드 "SWITCH", 피에조 모드 "PIEZO"
    function [4:0] mode_char;
        input [2:0] i;
        input       pm;
        begin
            case ({pm, i})
                4'b0000: mode_char = C_S;
                4'b0001: mode_char = C_W;
                4'b0010: mode_char = C_I;
                4'b0011: mode_char = C_T;
                4'b0100: mode_char = C_C;
                4'b0101: mode_char = C_H;
                4'b1000: mode_char = C_P;
                4'b1001: mode_char = C_I;
                4'b1010: mode_char = C_E;
                4'b1011: mode_char = C_Z;
                4'b1100: mode_char = C_O;
                default: mode_char = C_SP;
            endcase
        end
    endfunction

    // 상태 상자: 녹음 모드 "REC", 재생 중 "PLAY", 멈춤 "STOP"
    function [4:0] stat_char;
        input [1:0] i;
        input       p;
        input       r;
        begin
            if (r) begin
                case (i)
                    2'd0:    stat_char = C_R;
                    2'd1:    stat_char = C_E;
                    2'd2:    stat_char = C_C;
                    default: stat_char = C_SP;
                endcase
            end else begin
                case ({p, i})
                    3'b100:  stat_char = C_P;
                    3'b101:  stat_char = C_L;
                    3'b110:  stat_char = C_A;
                    3'b111:  stat_char = C_Y;
                    3'b000:  stat_char = C_S;
                    3'b001:  stat_char = C_T;
                    3'b010:  stat_char = C_O;
                    default: stat_char = C_P;
                endcase
            end
        end
    endfunction

    // 이름표 줄 (작은 글자, x = 16부터 16px 간격): TRACK  STEP  BPM  SOUND
    function [4:0] label_char;
        input [5:0] i;
        begin
            case (i)
                6'd0:  label_char = C_T;
                6'd1:  label_char = C_R;
                6'd2:  label_char = C_A;
                6'd3:  label_char = C_C;
                6'd4:  label_char = C_K;
                6'd8:  label_char = C_S;
                6'd9:  label_char = C_T;
                6'd10: label_char = C_E;
                6'd11: label_char = C_P;
                6'd16: label_char = C_B;
                6'd17: label_char = C_P;
                6'd18: label_char = C_M;
                6'd26: label_char = C_S;
                6'd27: label_char = C_O;
                6'd28: label_char = C_U;
                6'd29: label_char = C_N;
                6'd30: label_char = C_D;
                default: label_char = C_SP;
            endcase
        end
    endfunction

    // "PATTERN"
    function [4:0] pat_char;
        input [5:0] i;
        begin
            case (i)
                6'd0:    pat_char = C_P;
                6'd1:    pat_char = C_A;
                6'd2:    pat_char = C_T;
                6'd3:    pat_char = C_T;
                6'd4:    pat_char = C_E;
                6'd5:    pat_char = C_R;
                6'd6:    pat_char = C_N;
                default: pat_char = C_SP;
            endcase
        end
    endfunction

    // ---------- 자주 쓰는 값 ----------
    reg  [11:0] bcd;                                   // BPM (BCD 3자리)
    always @(posedge clk) begin
        bcd <= bin2bcd(bpm);
    end

    wire       sel_rec   = sel_trk[2];                             // 녹음 트랙을 고름
    wire       sel_has   = sel_rec && has_smp[sel_trk[1:0]];       // 그 트랙에 소리가 있음
    wire       step_ten  = (step >= 4'd9);                         // 칸 번호(1~16)의 십의 자리
    wire [3:0] step_one  = step_ten ? (step - 4'd9) : (step + 4'd1);

    // 값 줄 (큰 글자, x = 16부터 32px 간격): 트랙 이름, 칸 번호, BPM, 소리 종류
    function [4:0] value_char;
        input [4:0] i;
        begin
            case (i)
                5'd0:    value_char = name_char(sel_trk, 1'b0);
                5'd1:    value_char = name_char(sel_trk, 1'b1);
                5'd4:    value_char = !playing ? C_DS : (step_ten ? 5'd1 : 5'd0);
                5'd5:    value_char = !playing ? C_DS : {1'b0, step_one};
                5'd8:    value_char = (bcd[11:8] == 4'd0) ? C_SP : {1'b0, bcd[11:8]};
                5'd9:    value_char = {1'b0, bcd[7:4]};
                5'd10:   value_char = {1'b0, bcd[3:0]};
                5'd13:   value_char = !sel_rec ? C_S : (sel_has ? C_R : C_DS);
                5'd14:   value_char = !sel_rec ? C_Y : (sel_has ? C_E : C_DS);
                5'd15:   value_char = !sel_rec ? C_N : (sel_has ? C_C : C_DS);
                default: value_char = C_SP;
            endcase
        end
    endfunction

    // ---------- 지금 점이 화면의 어디인지 ----------
    // 칸 격자 (큰 패드와 전체 보기가 같이 씀)
    wire [9:0] gx    = hcnt - GX0;                     // 격자 왼쪽 끝에서 잰 x
    wire       in_gx = (hcnt >= GX0) && (hcnt < GX0 + 512);   // 격자 가로 범위 안
    wire [3:0] col   = gx[8:5];                        // 칸 0~15
    wire       cx_in = in_gx && (gx[4:0] < CELL_W);    // 칸 안 (칸 사이 4px 틈이 아님)
    wire       at_ph = playing && (col == step);       // 재생 위치의 칸

    // 전체 보기: 줄 번호(0~7)와 줄 안에서의 y (24px 간격)
    wire [9:0] oy    = vcnt - OV_Y0;
    wire       in_oy = (vcnt >= OV_Y0) && (vcnt < OV_Y0 + 192);
    wire [2:0] orow  = (oy >= 10'd168) ? 3'd7 : (oy >= 10'd144) ? 3'd6 :
                       (oy >= 10'd120) ? 3'd5 : (oy >= 10'd96)  ? 3'd4 :
                       (oy >= 10'd72)  ? 3'd3 : (oy >= 10'd48)  ? 3'd2 :
                       (oy >= 10'd24)  ? 3'd1 : 3'd0;
    wire [9:0] ory   = oy - {orow, 3'd0} - {1'b0, orow, 4'd0};     // oy - 24 × 줄
    wire       ov_in = in_oy && (ory < OV_H);                      // 전체 보기 칸의 세로 범위 안
    wire       o_cur = (orow == sel_trk);                          // 이 줄이 고른 트랙
    wire       o_emp = orow[2] && !has_smp[orow[1:0]];             // 비어 있는 녹음 트랙

    wire in_pad = (vcnt >= PAD_Y0) && (vcnt < PAD_Y1);             // 큰 패드의 세로 범위 안

    // ---------- 글자 영역 ----------
    //   큰 글자(4배): 글자 번호 = dx[9:5], 칸 = dx[4:2], 줄 = dy[4:2]
    //   작은 글자(2배): 글자 번호 = dx[9:4], 칸 = dx[3:1], 줄 = dy[3:1]
    //   글자 영역마다 왼쪽 위 모서리에서 잰 x(dx), y(dy)
    wire [9:0] dx16 = hcnt - 10'd16;
    wire [9:0] dxst = hcnt - 10'd488;
    wire [9:0] dxmd = hcnt - 10'd256;
    wire [9:0] dxnm = hcnt - 10'd28;
    wire [9:0] dy_title = vcnt - 10'd10;
    wire [9:0] dy_label = vcnt - 10'd60;
    wire [9:0] dy_value = vcnt - 10'd80;
    wire [9:0] dy_num   = vcnt - 10'd214;
    wire [9:0] dy_pat   = vcnt - 10'd250;
    wire [9:0] dy_name  = ory - 10'd2;

    //   지금 점이 어느 글자 영역 안에 있는지
    wire in_title = (hcnt >= 16)  && (hcnt < 208) && (vcnt >= 10)  && (vcnt < 42);
    wire in_stat  = (hcnt >= 488) && (hcnt < 616) && (vcnt >= 10)  && (vcnt < 42);
    wire in_mode  = (hcnt >= 256) && (hcnt < 448) && (vcnt >= 10)  && (vcnt < 42);
    wire in_label = (hcnt >= 16)  && (hcnt < 528) && (vcnt >= 60)  && (vcnt < 76);
    wire in_value = (hcnt >= 16)  && (hcnt < 528) && (vcnt >= 80)  && (vcnt < 112);
    wire in_num   = in_gx                         && (vcnt >= 214) && (vcnt < 230);
    wire in_pat   = (hcnt >= 16)  && (hcnt < 128) && (vcnt >= 250) && (vcnt < 266);
    wire in_name  = (hcnt >= 28)  && (hcnt < 60)  && in_oy && (ory >= 2) && (ory < 18);
    wire in_padn  = (hcnt >= 80)  && (hcnt < 96)  && in_oy && (ory >= 2) && (ory < 18);

    // 패드 번호: 피에조 모드에서 고른 트랙과 같은 묶음(합성음 / 녹음한 소리)의 줄에 1~4
    wire [4:0] pad_chr = (pad_mode && orow[2] == sel_trk[2]) ? {3'b000, orow[1:0]} + 5'd1 : C_SP;
    wire [9:0] dxpn    = hcnt - 10'd80;

    wire       t_big = in_title | in_mode | in_stat | in_value;    // 4배 글자
    wire       t_hit = in_title | in_mode | in_stat | in_label | in_value | in_num | in_pat | in_name | in_padn;

    // 칸 번호: 4칸 묶음의 첫 칸(1, 5, 9, 13)에만 적는다. 한 칸(32px)에 두 글자
    wire       num_ten = (col >= 4'd9);
    wire [3:0] num_one = num_ten ? (col - 4'd9) : (col + 4'd1);
    wire [4:0] num_chr = (col[1:0] != 2'd0) ? C_SP :
                         gx[4] ? {1'b0, num_one} : (num_ten ? 5'd1 : C_SP);

    // 지금 점에 그릴 글자 코드, 글자 안의 칸(t_col)과 줄(t_row), 글자색(t_fg)
    wire [4:0] t_code = in_title ? title_char(dx16[9:5]) :
                        in_mode  ? mode_char(dxmd[7:5], pad_mode) :
                        in_stat  ? stat_char(dxst[6:5], playing, rec_on) :
                        in_label ? label_char(dx16[9:4]) :
                        in_value ? value_char(dx16[9:5]) :
                        in_num   ? num_chr :
                        in_pat   ? pat_char(dx16[9:4]) :
                        in_padn  ? pad_chr :
                                   name_char(orow, dxnm[4]);

    wire [9:0] t_dx  = in_stat ? dxst : in_mode ? dxmd : in_num ? gx : in_name ? dxnm : in_padn ? dxpn : dx16;
    wire [9:0] t_dy  = (in_title | in_mode | in_stat) ? dy_title : in_label ? dy_label :
                       in_value ? dy_value : in_num ? dy_num : in_pat ? dy_pat : dy_name;
    wire [2:0] t_col = t_big ? t_dx[4:2] : t_dx[3:1];
    wire [2:0] t_row = t_big ? t_dy[4:2] : t_dy[3:1];

    wire       snd_val = in_value && (dx16[9:5] >= 5'd13);         // SOUND 값 자리
    wire [11:0] t_fg = in_stat  ? (rec_on ? K_TXT : (playing ? K_BG : K_STOPT)) :
                       in_mode  ? (pad_mode ? K_ACC : K_DIM) :
                       in_label ? K_DIM :
                       in_pat   ? K_DIM :
                       in_num   ? K_DIM :
                       in_name  ? (flash[orow] ? K_ACC : (o_cur ? K_TXT : (o_emp ? K_FAINT : K_DIM))) :
                       in_padn  ? (flash[orow] ? K_ACC : K_DIM) :
                       snd_val  ? (!sel_rec ? K_TXT : (sel_has ? K_ACC : K_FAINT)) :
                                  K_TXT;

    // ---------- 글자가 아닌 부분의 색 ----------
    wire in_box   = (hcnt >= 480) && (hcnt < 624) && (vcnt >= 6) && (vcnt < 44);     // 상태 상자
    wire in_div   = in_gx && (gx >= 10'd122) && (gx[6:1] == 6'd61) &&               // 4칸 묶음 사이 세로선
                    (vcnt >= OV_Y0 - 4) && (vcnt < OV_Y0 + 192);
    wire in_hline = (hcnt >= 16) && (hcnt < 624) && (vcnt >= 240) && (vcnt < 242);   // 가로 구분선
    wire in_mark  = cx_in && at_ph && (vcnt >= 204) && (vcnt < 208);                 // 패드 아래 재생 위치
    wire in_selm  = (hcnt >= 16) && (hcnt < 21) && ov_in && o_cur;                   // 고른 트랙 표시

    wire pad_on = all_bits[{sel_trk, col}];    // 큰 패드: 고른 트랙의 이 칸이 켜짐
    wire ov_on  = all_bits[{orow, col}];       // 전체 보기: 이 줄 트랙의 이 칸이 켜짐

    wire [11:0] pad_rgb = pad_on ? (at_ph ? K_ACC : K_TXT) : (at_ph ? K_LINE : K_BAR);                   // 큰 패드 칸 색
    wire [11:0] ov_rgb  = ov_on  ? (at_ph ? K_ACC : (o_cur ? K_TXT : K_DIM)) : (at_ph ? K_LINE : K_BAR); // 전체 보기 칸 색

    // 바탕색: 위에 있는 조건이 먼저 (상태 상자 > 상태 표시줄 > 큰 패드 > ... > 바탕)
    wire [11:0] bg_rgb = in_box            ? (rec_on ? K_REC : (playing ? K_ACC : K_LINE)) :
                         (vcnt < 48)       ? K_BAR  :
                         (vcnt < 50)       ? K_LINE :
                         (in_pad && cx_in) ? pad_rgb :
                         in_mark           ? K_ACC  :
                         in_hline          ? K_LINE :
                         (ov_in && cx_in)  ? ov_rgb :
                         in_div            ? K_LINE :
                         in_selm           ? K_ACC  :
                                             K_BG;

    // ---------- 1단: 위치와 색 판단 ----------
    reg        s1_vid, s1_txt;     // 보이는 영역, 글자 칸 안 (5x7 범위)
    reg [4:0]  s1_code;            // 글자 코드
    reg [5:0]  s1_tidx;            // 글자 안의 점 번호 (줄 x 5 + 칸)
    reg [11:0] s1_fg, s1_bg;       // 글자색, 바탕색

    always @(posedge clk) begin
        s1_vid  <= video_on;
        s1_txt  <= t_hit && (t_col < 3'd5) && (t_row < 3'd7);   // 글자 사이 여백은 바탕색
        s1_code <= t_code;
        s1_tidx <= t_row * 5 + t_col;
        s1_fg   <= t_fg;
        s1_bg   <= bg_rgb;
    end

    // ---------- 2단: 글자 점이면 글자색, 아니면 바탕색 ----------
    reg [11:0] s2_rgb;             // 이 점의 최종 색

    always @(posedge clk) begin
        if (!s1_vid)
            s2_rgb <= 12'h000;
        else if (s1_txt && glyph_bit(s1_code, s1_tidx))
            s2_rgb <= s1_fg;
        else
            s2_rgb <= s1_bg;
    end

    // ---------- 출력: pix_en에 맞춰 내보냄 ----------
    always @(posedge clk) begin
        if (rst)
            {vga_r, vga_g, vga_b} <= 12'h000;
        else if (pix_en)
            {vga_r, vga_g, vga_b} <= s2_rgb;
    end
endmodule
