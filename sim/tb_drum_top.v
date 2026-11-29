`timescale 1ns / 1ps
// =============================================================
// 모듈 : tb_drum_top (시뮬레이션 전용, 합성하지 않음)
// 기능 : drum_top 통합 테스트. 보드에서 손으로 하는 조작을 순서대로 흉내 내고 [PASS]/[FAIL]로 출력한다.
// 위치 : sim 폴더. drum_top과 모든 하위 모듈을 같이 컴파일한다.
// -------------------------------------------------------------
//   시뮬레이션 시간을 줄이려고 클럭 수를 100배 줄인 파라미터를 쓴다.
//   (1ms -> 100클럭, 샘플 간격 2000 -> 20클럭, STEP_T 15억 -> 1500만)
//   칸 하나에 들어가는 샘플 수(6,250개)는 실제 보드와 같다.
//   마이크도 같은 비율로 줄인다: 2클럭에 1비트, 10비트에 1샘플 (20클럭에 1샘플).
//   마이크 필터를 실제 속도(2.5MHz, 50배)로 확인하는 것은 별도 단위 테스트에서 한다.
//
//   빈 악보에서 시작해 재생 중에 칸을 하나씩 쌓아 가며 확인한다.
//   1) 리셋 직후: 8트랙 모두 빈 칸, 7세그 "bd   120", LED 모두 꺼짐
//      (스위치 몇 개가 올라간 채로 켜도 칸이 켜지지 않아야 함)
//   2) BTNC 재생: 첫 마디 동안 트리거 0개, 소리 표시 LED(LD16) 꺼짐,
//      LED에는 재생 위치만 보임
//   3) SW15, SW7 -> 킥 1, 9번 칸. 바로 다음 마디의 트리거 확인
//   4) BTND 스네어 선택, SW11, SW3 -> 스네어 5, 13번 칸
//   5) BTND 닫힌 하이햇 선택, 홀수 칸 스위치 8개 -> 8비트 완성
//   6) BTNR 4번 -> BPM 140, 칸 간격 확인
//   7) 정지 후 LED 확인, CPU RESET -> 다시 빈 악보
//   8) r4에서는 녹음 안 됨, 녹음 트랙 r2 선택 -> BTNC 길게 -> 녹음 모드("rEC", LED 막대) -> 마이크 소리 -> r2에 저장
//      (합성음 트랙을 고른 상태에서는 길게 눌러도 녹음 모드로 들어가지 않음)
//   9) 재생: 킥, 스네어 합성음과 녹음한 소리가 같이 남
//  10) 녹음 모드에서 BTNC를 한 번 더 길게 -> 녹음 지우기 (r2 칸에서 소리가 나지 않음)
//  11) 녹음 모드에서 BTNC 짧게 -> 취소
//  12) 다시 녹음한 뒤 CPU RESET -> 녹음한 소리와 악보가 모두 지워짐
//  13) 스위치 모드(켤 때): 스위치로 칸을 켬, 피에조 패드는 무시
//  14) BTND 1초 -> 피에조 모드 ("bd P 120"): 패드 1~4 = 킥, 스네어, 닫힌·열린 하이햇,
//      스위치를 젖혀도 악보 그대로, LED = SW0 올림이면 패드 진단, 내림이면 16칸 악보
//  15) 피에조 모드에서 재생: 악보는 계속 연주, 친 패드는 가까운 칸에 기록되어 다음 마디부터 반복
//      (앞쪽 절반 = 지금 칸, 뒤쪽 절반 = 다음 칸, 두 번 울리지 않음),
//      LED 16칸에 재생 위치, SW0 올리면 박자 표시
//  16) r2를 고르면 패드 1~4 = r1~r4
//  17) 피에조 모드에서 녹음 모드: 패드 소리 없음, 녹음 대기는 그대로 (패드가 녹음을 막지 않음), BTND 길게는 무시
//  18) BTND 1초 -> 다시 스위치 모드: 패드 무시, 스위치로 칸 켜기, BTND 짧게 = 다음 트랙
//   소리 샘플은 drum_audio.txt로 저장 (WAV 변환용)
//
//   QUICK = 1 로 컴파일하면 2)~7)을 건너뛴다 (iverilog -Ptb_drum_top.QUICK=1).
//   ONLY_PADS = 1 이면 2)~12)를 건너뛰고 모드·패드만 확인한다 (iverilog -Ptb_drum_top.ONLY_PADS=1).
//   NO_REC = 1 이면 8)~12)(녹음)를 건너뛴다. QUICK=1 실행과 NO_REC=1 실행을 합치면 전체가 된다.
// =============================================================
module tb_drum_top;
    parameter QUICK     = 0;     // 1 = 2~7번 건너뜀
    parameter ONLY_PADS = 0;     // 1 = 2~12번 건너뛰고 모드·패드(13~18번)만
    parameter NO_REC    = 0;     // 1 = 녹음(8~12번) 건너뜀
    parameter REC_LEN   = 12500;  // 녹음에 걸리는 마이크 샘플 수 (시뮬레이션 시간을 줄이려고 0.25초)
    localparam LOOP_LEN = REC_LEN / 2;   // r1, r2 길이 (25kHz 샘플). 보드에서는 100,000 = 4초

    localparam SAMPLE_DIV = 20;            // 샘플 간격 20클럭 (보드는 2,000클럭 = 50kHz)
    localparam MS_DIV     = 100;           // 1ms를 100클럭으로 (보드는 100,000클럭)
    localparam [31:0] STEP_T = 32'd15000000;   // 칸 길이 계산값 (보드는 1,500,000,000)
    localparam PDM_DIV    = 2;             // 2클럭에 마이크 1비트
    localparam CIC_R      = 10;            // 10비트에 1샘플
    localparam CIC_SHIFT  = 0;             // 마이크 최대 입력 = +-10,000
    localparam STEP_CLK   = 125000;        // 120 BPM에서 칸 하나

    reg clk = 1'b0;
    always #5 clk = ~clk;                  // 100MHz

    reg        cpu_resetn = 1'b1;
    reg        btnc = 1'b0, btnu = 1'b0, btnd = 1'b0, btnl = 1'b0, btnr = 1'b0;
    reg [15:0] sw = 16'b1000_0100_0010_0001;   // 켤 때 스위치 4개가 올라가 있는 상태

    wire [15:0] led;
    wire        ca, cb, cc, cd, ce, cf, cg, dp;
    wire [7:0]  an;
    wire        aud_pwm, aud_sd, led16_r, led17_r, led17_g, led17_b;
    wire        m_clk, m_lrsel;
    reg         m_data = 1'b0;
    reg  [3:0]  pad = 4'b0000;             // 피에조 패드 4개 (LM393 출력, 가만히 있으면 0)
    pullup (aud_pwm);                      // 보드의 풀업 저항 역할

    drum_top #(.SAMPLE_DIV(SAMPLE_DIV), .MS_DIV(MS_DIV), .STEP_T(STEP_T),
               .PDM_DIV(PDM_DIV), .CIC_R(CIC_R), .CIC_SHIFT(CIC_SHIFT), .LOOP_LEN(LOOP_LEN),
               .PAD_MIN_HI(10)) dut (
        .CLK100MHZ(clk), .CPU_RESETN(cpu_resetn),
        .BTNC(btnc), .BTNU(btnu), .BTND(btnd), .BTNL(btnl), .BTNR(btnr),
        .SW(sw), .LED(led),
        .CA(ca), .CB(cb), .CC(cc), .CD(cd), .CE(ce), .CF(cf), .CG(cg), .DP(dp),
        .AN(an), .AUD_PWM(aud_pwm), .AUD_SD(aud_sd), .LED16_R(led16_r),
        .LED17_R(led17_r), .LED17_G(led17_g), .LED17_B(led17_b),
        .M_CLK(m_clk), .M_DATA(m_data), .M_LRSEL(m_lrsel), .PAD(pad),
        .VGA_R(), .VGA_G(), .VGA_B(), .VGA_HS(), .VGA_VS()
    );

    integer cycle = 0;
    integer errors = 0;
    integer flog, faud;
    always @(posedge clk) cycle <= cycle + 1;

    // ---------- 마이크 모델: 2차 시그마-델타 변조기 ----------
    //   mic_amp > 0 이면 주기 50샘플(1kHz에 해당)인 사인파가 점점 작아지며 나온다.
    //   mic_amp = 0.5 면 마이크 값의 최댓값이 약 5,000이다.
    real    mic_amp = 0.0, mic_u = 0.0;
    real    sd1 = 0.0, sd2 = 0.0, sdy = 1.0;
    integer mic_k = 0;
    always @(negedge m_clk) begin
        if (mic_amp > 0.0) begin
            mic_u = mic_amp * $sin(6.283185307 * mic_k / (50.0 * CIC_R))
                            * $exp(-1.0 * mic_k / (4000.0 * CIC_R));
            mic_k = mic_k + 1;
        end else begin
            mic_u = 0.0;
            mic_k = 0;
        end
        sd1 = sd1 + mic_u - sdy;
        sd2 = sd2 + sd1 - sdy;
        sdy = (sd2 >= 0.0) ? 1.0 : -1.0;
        #1 m_data = (sd2 >= 0.0);
    end

    // ---------- 트리거와 소리 기록 ----------
    initial begin
        flog = $fopen("drum_trig.txt", "w");
        faud = $fopen("drum_audio.txt", "w");
    end
    always @(posedge clk) begin
        if (dut.trig != 4'd0)
            $fdisplay(flog, "%0d %0d %b %0d", cycle, dut.step, dut.trig, dut.bpm);
        if (dut.sample_en)
            $fdisplay(faud, "%0d %0d %0d %0d %0d %0d", dut.mix, dut.w_bd, dut.w_sd, dut.w_ch, dut.w_oh, dut.w_sp);
    end

    // 트리거 수, 소리 표시 LED(LD16)가 켜진 클럭 수, 소리가 0이 아닌 샘플 수
    // (negedge에서 읽어서 경합 없음)
    integer trig_total = 0;
    integer loud_cnt   = 0;
    integer nz_bd = 0, nz_sd = 0, nz_sp = 0;
    reg [7:0] trig_seen = 8'd0;            // 그동안 나온 트리거 (트랙별 OR)
    always @(negedge clk) begin
        if (dut.trig != 4'd0)  trig_total = trig_total + 1;
        trig_seen = trig_seen | dut.trig;
        if (led16_r === 1'b1)  loud_cnt   = loud_cnt + 1;
        if (dut.sample_en) begin
            if (dut.w_bd != 12'sd0) nz_bd = nz_bd + 1;
            if (dut.w_sd != 12'sd0) nz_sd = nz_sd + 1;
            if (dut.w_sp != 13'sd0) nz_sp = nz_sp + 1;
        end
    end

    // ---------- 7세그먼트 해독 ----------
    function [7:0] seg2chr;
        input [6:0] s;     // {g,f,e,d,c,b,a}, 1 = 켜짐
        begin
            case (s)
                7'b0111111: seg2chr = "0";
                7'b0000110: seg2chr = "1";
                7'b1011011: seg2chr = "2";
                7'b1001111: seg2chr = "3";
                7'b1100110: seg2chr = "4";
                7'b1101101: seg2chr = "5";
                7'b1111101: seg2chr = "6";
                7'b0000111: seg2chr = "7";
                7'b1111111: seg2chr = "8";
                7'b1101111: seg2chr = "9";
                7'b1111100: seg2chr = "b";
                7'b1011110: seg2chr = "d";
                7'b0111001: seg2chr = "C";
                7'b1110110: seg2chr = "H";
                7'b1010000: seg2chr = "r";
                7'b1111001: seg2chr = "E";
                7'b1110011: seg2chr = "P";
                7'b0000000: seg2chr = " ";
                default:    seg2chr = "?";
            endcase
        end
    endfunction

    reg [63:0] disp;      // 8글자, 왼쪽 자리부터
    reg [7:0]  disp_dp;   // 자리별 소수점 (1 = 켜짐, bit 0 = 오른쪽 끝)
    task read_display;
        integer n, d;
        begin
            disp    = "????????";
            disp_dp = 8'd0;
            for (n = 0; n < 8 * MS_DIV * 2; n = n + 1) begin
                @(posedge clk);
                for (d = 0; d < 8; d = d + 1)
                    if (an[d] == 1'b0) begin
                        disp[d*8 +: 8] = seg2chr(~{cg, cf, ce, cd, cc, cb, ca});
                        disp_dp[d]     = ~dp;
                    end
            end
        end
    endtask

    task check_display;    // 7세그 8자리를 읽어서 기대한 글자와 비교
        input [63:0] expect;   // 기대하는 글자 8개 (예: "bd P 120")
        begin
            read_display;
            if (disp == expect)
                $display("[PASS] 7seg = \"%s\"", disp);
            else begin
                $display("[FAIL] 7seg = \"%s\" (expected \"%s\")", disp, expect);
                errors = errors + 1;
            end
        end
    endtask

    task check_led;        // LED 16개를 기대한 값과 비교
        input [15:0] expect;   // 기대하는 LED (왼쪽 비트 = LED15)
        begin
            repeat (10) @(posedge clk);
            if (led == expect)
                $display("[PASS] LED = %b", led);
            else begin
                $display("[FAIL] LED = %b (expected %b)", led, expect);
                errors = errors + 1;
            end
        end
    endtask

    task check_empty;      // 8트랙 모두 빈 칸, 정지 상태, 녹음한 소리 없음
        begin
            if (dut.all_bits === 128'd0 && dut.playing === 1'b0 && dut.has_smp === 4'd0)
                $display("[PASS] 8트랙 모두 빈 칸, 정지 상태, 녹음한 소리 없음");
            else begin
                $display("[FAIL] 악보 = %h, playing = %b, has_smp = %b", dut.all_bits, dut.playing, dut.has_smp);
                errors = errors + 1;
            end
        end
    endtask

    task check_cond;       // 조건 확인. 설명은 바로 뒤의 $display가 같은 줄에 이어서 찍는다
        input ok;              // 1이면 PASS
        begin
            if (ok === 1'b1)
                $write("[PASS] ");
            else begin
                $write("[FAIL] ");
                errors = errors + 1;
            end
        end
    endtask

    // ---------- 버튼, 스위치 조작 ----------
    task press_button;
        input integer which;   // 0 C, 1 U, 2 D, 3 L, 4 R
        begin
            case (which)
                0: btnc = 1'b1;
                1: btnu = 1'b1;
                2: btnd = 1'b1;
                3: btnl = 1'b1;
                4: btnr = 1'b1;
            endcase
            repeat (MS_DIV * 15) @(posedge clk);      // 15ms 누름
            btnc = 1'b0; btnu = 1'b0; btnd = 1'b0; btnl = 1'b0; btnr = 1'b0;
            repeat (MS_DIV * 15) @(posedge clk);      // 15ms 뗌 (BTNC는 뗀 뒤 8ms에 동작)
        end
    endtask

    task long_press;           // BTNC를 600ms 누름 (500ms에서 '길게'로 인식)
        begin
            btnc = 1'b1;
            repeat (MS_DIV * 600) @(posedge clk);
            btnc = 1'b0;
            repeat (MS_DIV * 15) @(posedge clk);
        end
    endtask

    task long_press_d;         // BTND를 1.1초 누름 (1초에서 '길게' = 모드 전환)
        begin
            btnd = 1'b1;
            repeat (MS_DIV * 1100) @(posedge clk);
            btnd = 1'b0;
            repeat (MS_DIV * 15) @(posedge clk);
        end
    endtask

    task flip_switch;
        input integer n;       // SW 번호
        begin
            sw[n] = ~sw[n];
            repeat (MS_DIV * 3) @(posedge clk);
        end
    endtask

    // 비교기 출력 한 번 (짧은 잡음 + 떨림 섞인 펄스)
    task strike;
        input integer p;       // 패드 번호 0~3 (= 패드 1~4)
        begin
            pad[p] = 1'b1; repeat (3)   @(posedge clk); pad[p] = 1'b0; repeat (40) @(posedge clk);
            pad[p] = 1'b1; repeat (30)  @(posedge clk); pad[p] = 1'b0; repeat (5)  @(posedge clk);
            pad[p] = 1'b1; repeat (150) @(posedge clk); pad[p] = 1'b0; repeat (10) @(posedge clk);
            pad[p] = 1'b1; repeat (20)  @(posedge clk); pad[p] = 1'b0;
        end
    endtask

    // ---------- 녹음 상태 기다리기 (각각 시간 제한 있음) ----------
    task wait_listen;          // 소리를 기다리는 상태까지 (최대 1초)
        integer n;
        begin
            n = 0;
            while (dut.rec_listen !== 1'b1 && n < MS_DIV * 1000) begin @(posedge clk); n = n + 1; end
            if (dut.rec_listen !== 1'b1) begin
                $display("[FAIL] 소리를 기다리는 상태가 되지 않음");
                errors = errors + 1;
            end
        end
    endtask

    task wait_rec;             // 녹음이 시작될 때까지 (최대 100ms)
        integer n;
        begin
            n = 0;
            while (dut.rec_now !== 1'b1 && n < MS_DIV * 100) begin @(posedge clk); n = n + 1; end
            if (dut.rec_now !== 1'b1) begin
                $display("[FAIL] 녹음이 시작되지 않음");
                errors = errors + 1;
            end
        end
    endtask

    task wait_done;            // 녹음이 끝날 때까지 (녹음 길이 + 20ms)
        integer n;
        begin
            n = 0;
            while (dut.rec_now === 1'b1 && n < SAMPLE_DIV * REC_LEN + MS_DIV * 20) begin @(posedge clk); n = n + 1; end
            if (dut.rec_now === 1'b1) begin
                $display("[FAIL] 녹음이 끝나지 않음");
                errors = errors + 1;
            end
            repeat (10) @(posedge clk);
        end
    endtask

    integer c17_r, c17_g, c17_b;
    task count_led17;          // LD17 세 색이 1,024클럭 중 몇 클럭 켜지는지
        integer n;
        begin
            c17_r = 0; c17_g = 0; c17_b = 0;
            for (n = 0; n < 1024; n = n + 1) begin
                @(negedge clk);
                if (led17_r === 1'b1) c17_r = c17_r + 1;
                if (led17_g === 1'b1) c17_g = c17_g + 1;
                if (led17_b === 1'b1) c17_b = c17_b + 1;
            end
        end
    endtask

    // ---------- 칸 단위 기다리기와 마디 검사 ----------
    task wait_step;            // n번 칸(0~15)에 도착하는 순간까지 기다림
        input [3:0] n;         // 기다릴 칸 (0 = 1번 칸)
        begin
            @(negedge clk);
            while (!(dut.step_en && dut.step == n)) @(negedge clk);
        end
    endtask

    function [127:0] row_str;  // 16칸을 1번 칸부터 'x'(침) '.'(안 침) 글자로
        input [15:0] r;        // 16칸 (bit i = (i+1)번 칸)
        integer k;
        begin
            for (k = 0; k < 16; k = k + 1)
                row_str[(15 - k) * 8 +: 8] = r[k] ? "x" : ".";
        end
    endfunction

    // 다음 마디 1번 칸부터 16칸 동안 악기별 트리거를 모아 기대한 악보와 비교한다.
    // 1번 칸에서 16번 칸까지 걸린 클럭 수(15칸)로 칸 간격도 확인한다.
    task check_bar;
        input [15:0] e_bd, e_sd, e_ch, e_oh;   // bit i = (i+1)번 칸
        input integer bpm_now;                 // 지금 BPM (칸 간격 확인용)
        reg   [15:0] g_bd, g_sd, g_ch, g_oh;
        reg          order_ok;
        integer      k, c0, span, want, loud0;
        begin
            g_bd = 16'd0; g_sd = 16'd0; g_ch = 16'd0; g_oh = 16'd0;
            order_ok = 1'b1;
            wait_step(4'd0);
            c0    = cycle;
            loud0 = loud_cnt;
            for (k = 0; k < 16; k = k + 1) begin
                if (k > 0) begin
                    @(negedge clk);
                    while (!dut.step_en) @(negedge clk);
                end
                if (dut.step != k) order_ok = 1'b0;
                g_bd[k] = dut.trig[0];
                g_sd[k] = dut.trig[1];
                g_ch[k] = dut.trig[2];
                g_oh[k] = dut.trig[3];
            end
            span = cycle - c0;
            want = (15 * STEP_T) / bpm_now;

            if (order_ok && g_bd == e_bd && g_sd == e_sd && g_ch == e_ch && g_oh == e_oh)
                $display("[PASS] 마디 트리거 (왼쪽부터 1~16번 칸)");
            else begin
                $display("[FAIL] 마디 트리거 (기대: BD %s SD %s CH %s OH %s)",
                         row_str(e_bd), row_str(e_sd), row_str(e_ch), row_str(e_oh));
                errors = errors + 1;
            end
            $display("         BD %s", row_str(g_bd));
            $display("         SD %s", row_str(g_sd));
            $display("         CH %s", row_str(g_ch));
            $display("         OH %s", row_str(g_oh));

            if (span >= want - 1 && span <= want + 1)
                $display("[PASS] 칸 간격 %.1f클럭 = 실제 보드 %.4f초 (%0d BPM)",
                         span / 15.0, span / 15.0 * 1.0e-6, bpm_now);
            else begin
                $display("[FAIL] 칸 간격 %.1f클럭 (기대 %.1f, %0d BPM)",
                         span / 15.0, want / 15.0, bpm_now);
                errors = errors + 1;
            end

            // 친 칸이 있으면 소리 표시 LED가 켜져야 한다
            if (((e_bd | e_sd | e_ch | e_oh) != 16'd0) == (loud_cnt > loud0))
                $display("[PASS] LD16 %0d클럭 켜짐", loud_cnt - loud0);
            else begin
                $display("[FAIL] LD16 %0d클럭 켜짐", loud_cnt - loud0);
                errors = errors + 1;
            end
        end
    endtask

    always #5000000 $fflush;               // 진행 상황을 파일에 바로 쓰기

    // ---------- 시나리오 ----------
    initial begin
        repeat (1000) @(posedge clk);

        $display("--- 1) 리셋 직후: 빈 악보 (스위치 4개가 올라간 채로 켬)");
        check_display("bd   120");
        check_led(16'b0000_0000_0000_0000);
        check_empty;
        check_cond(m_lrsel === 1'b0 && disp_dp === 8'd0); $display("마이크 채널 선택 0, 소수점 꺼짐");

        if (QUICK == 0 && ONLY_PADS == 0) begin
            $display("--- 2) 재생: 소리 없이 재생 위치만 움직임");
            trig_total = 0;
            loud_cnt   = 0;
            press_button(0);
            wait_step(4'd15);                              // 첫 마디 16번 칸까지
            if (trig_total == 0 && loud_cnt == 0)
                $display("[PASS] 첫 마디 트리거 0개, LD16 꺼짐");
            else begin
                $display("[FAIL] 첫 마디 트리거 %0d개, LD16 %0d클럭 켜짐", trig_total, loud_cnt);
                errors = errors + 1;
            end
            check_led(16'b0000_0000_0000_0001);           // 지금 칸(16번)만 켜짐

            $display("--- 3) 킥 1, 9번 칸 (SW15, SW7)");
            flip_switch(15); flip_switch(7);
            check_bar(16'b0000_0001_0000_0001, 16'd0, 16'd0, 16'd0, 120);

            // 'S'는 숫자 5와 세그먼트 모양이 같아서 해독하면 "5"로 읽힌다
            $display("--- 4) 스네어 선택, 5, 13번 칸 (SW11, SW3)");
            press_button(2);
            check_display("5d   120");
            flip_switch(11); flip_switch(3);
            check_bar(16'b0000_0001_0000_0001, 16'b0001_0000_0001_0000, 16'd0, 16'd0, 120);

            $display("--- 5) 닫힌 하이햇 선택, 홀수 칸 8개 (SW15, 13, 11, 9, 7, 5, 3, 1)");
            press_button(2);
            check_display("CH   120");
            flip_switch(15); flip_switch(13); flip_switch(11); flip_switch(9);
            flip_switch(7);  flip_switch(5);  flip_switch(3);  flip_switch(1);
            check_bar(16'b0000_0001_0000_0001, 16'b0001_0000_0001_0000,
                      16'b0101_0101_0101_0101, 16'd0, 120);

            $display("--- 6) BPM 140");
            press_button(4); press_button(4); press_button(4); press_button(4);
            check_display("CH   140");
            check_bar(16'b0000_0001_0000_0001, 16'b0001_0000_0001_0000,
                      16'b0101_0101_0101_0101, 16'd0, 140);

            $display("--- 7) 정지, CPU RESET");
            press_button(0);
            check_led(16'b1010_1010_1010_1010);           // 닫힌 하이햇 홀수 칸
            if (aud_sd !== 1'b1) begin
                $display("[FAIL] AUD_SD = %b", aud_sd);
                errors = errors + 1;
            end
            cpu_resetn = 1'b0;
            repeat (MS_DIV * 5) @(posedge clk);
            cpu_resetn = 1'b1;
            repeat (MS_DIV * 20) @(posedge clk);          // 스위치 6개가 올라간 채로 20ms
            check_display("bd   120");
            check_led(16'b0000_0000_0000_0000);
            check_empty;
        end

        if (ONLY_PADS == 0 && NO_REC == 0) begin
        $display("--- 8) 녹음: 녹음 트랙 r2에 마이크 소리 넣기 (r3, r4는 녹음 안 됨)");
        flip_switch(15);                               // 킥 1번 칸
        press_button(2);                               // 스네어 선택
        flip_switch(11); flip_switch(3);               // 스네어 5, 13번 칸
        check_led(16'b0000_1000_0000_1000);
        long_press;                                    // 합성음 트랙에서는 길게 눌러도 녹음 안 됨
        check_cond(dut.rec_busy === 1'b0 && dut.playing === 1'b0); $display("합성음 트랙에서 길게 누르면 아무 일도 없음");
        press_button(1); press_button(1);              // Sd -> bd -> r4
        check_display("r4   120");
        long_press;                                    // r4에서 길게 눌러도 녹음 안 됨
        check_cond(dut.rec_busy === 1'b0); $display("r4에서 길게 누르면 아무 일도 없음 (녹음은 r1, r2만)");
        press_button(1); press_button(1);              // r4 -> r3 -> r2
        check_display("r2   120");
        flip_switch(13); flip_switch(5);               // r2의 3, 11번 칸
        check_led(16'b0010_0000_0010_0000);
        long_press;                                    // BTNC 길게 -> 녹음 모드
        check_display("r2   rEC");
        check_cond(dut.rec_busy === 1'b1 && dut.playing === 1'b0); $display("녹음 모드, 재생은 정지");
        check_cond((led & 16'hF7FF) == 16'd0); $display("LED가 소리 크기 막대로 바뀜 (조용할 때는 기준 자리만 깜빡임)");
        wait_listen;
        count_led17;
        check_cond(c17_b == 128 && c17_r == 0 && c17_g == 0); $display("LD17 파랑 (소리 기다림, 1/8 밝기)");
        press_button(4);                               // 녹음 모드의 BTNR = 기준 크기 올리기
        check_cond(dut.u_rec.thr_idx === 4'd5 && dut.bpm === 8'd120); $display("BTNR: 기준 크기 4 -> 5, BPM은 120 그대로");
        check_cond(dut.rec_busy === 1'b1 && dut.rec_listen === 1'b0); $display("버튼을 누른 직후에는 소리를 받지 않음");
        wait_listen;
        mic_amp = 0.5;                                 // 마이크에 소리
        wait_rec;
        count_led17;
        check_cond(c17_r == 128 && c17_b == 0); $display("LD17 빨강 (녹음 중)");
        check_cond(((led | 16'h0400) & 16'hFF00) == 16'hFF00); $display("LED 막대가 소리 크기를 따라 올라감");
        wait_done;
        mic_amp = 0.0;
        check_cond(dut.has_smp === 4'b0010 && dut.rec_busy === 1'b0); $display("r2에 저장, 녹음 모드 끝");
        $display("         저장한 소리의 최댓값 %0d, 재생 배율 2^%0d", dut.u_smp.peak, dut.u_smp.gain1);
        check_cond(dut.u_smp.peak > 15'd4096 && dut.u_smp.peak < 15'd5200 && dut.u_smp.gain1 === 4'd2); $display("최댓값이 약 5,000이고 재생 배율 4배");
        count_led17;
        check_cond(c17_g == 128 && c17_r == 0); $display("LD17 초록 (녹음 완료)");
        nz_sp = 0;
        check_display("r2   120");
        check_cond(disp_dp === 8'b0100_0000); $display("트랙 이름 뒤에 점 (녹음한 소리 있음)");
        check_led(16'b0010_0000_0010_0000);            // LED는 다시 r2 악보
        repeat (SAMPLE_DIV * REC_LEN) @(posedge clk);
        check_cond(nz_sp > REC_LEN / 2); $display("녹음 직후 한 번 들려줌");

        $display("--- 9) 재생: 합성음과 녹음한 소리가 같이 남");
        nz_bd = 0; nz_sd = 0; nz_sp = 0;
        press_button(0);
        check_bar(16'b0000_0000_0000_0001, 16'b0001_0000_0001_0000, 16'd0, 16'd0, 120);
        check_cond(nz_sp > 0 && nz_sd > 0 && nz_bd > 0); $display("킥, 스네어, 녹음한 소리가 모두 남");
        check_cond(dut.trig[7:4] === 4'd0 && dut.all_bits[95:80] === 16'h0404); $display("r2 악보는 3, 11번 칸");
        $display("         0이 아닌 샘플 수: 킥 %0d, 스네어 합성음 %0d, 녹음한 소리 %0d", nz_bd, nz_sd, nz_sp);

        $display("--- 10) 녹음 모드에서 BTNC를 한 번 더 길게: 녹음 지우기");
        long_press;                                    // 재생 중에 길게 -> 재생이 멈추고 녹음 모드
        check_cond(dut.rec_busy === 1'b1 && dut.playing === 1'b0); $display("재생 중에 길게 누르면 재생이 멈춤");
        wait_listen;
        long_press;                                    // 한 번 더 길게 -> 지우기
        check_cond(dut.has_smp === 4'b0000 && dut.rec_busy === 1'b0); $display("r2의 녹음이 지워짐");
        nz_sd = 0; nz_sp = 0;
        press_button(0);
        check_bar(16'b0000_0000_0000_0001, 16'b0001_0000_0001_0000, 16'd0, 16'd0, 120);
        check_cond(nz_sd > 0 && nz_sp == 0); $display("r2 칸에서는 소리가 나지 않고 합성음만 남");

        $display("--- 11) 녹음 모드에서 BTNC 짧게: 취소");
        long_press;
        wait_listen;
        press_button(0);                               // 취소 (재생은 시작하지 않음)
        check_cond(dut.rec_busy === 1'b0 && dut.playing === 1'b0 && dut.has_smp === 4'b0000); $display("취소됨: 녹음 모드 끝, 정지 상태, 녹음한 소리 없음");
        check_display("r2   120");
        check_cond(disp_dp === 8'd0); $display("점 꺼짐");

        $display("--- 12) 다시 녹음한 뒤 CPU RESET");
        long_press;
        wait_listen;
        mic_amp = 0.5;
        wait_rec;
        wait_done;
        mic_amp = 0.0;
        check_cond(dut.has_smp === 4'b0010); $display("지운 트랙에 다시 녹음");
        if (aud_sd !== 1'b1) begin
            $display("[FAIL] AUD_SD = %b", aud_sd);
            errors = errors + 1;
        end
        cpu_resetn = 1'b0;
        repeat (MS_DIV * 5) @(posedge clk);
        cpu_resetn = 1'b1;
        repeat (MS_DIV * 20) @(posedge clk);
        check_display("bd   120");
        check_led(16'b0000_0000_0000_0000);
        check_empty;

        end   // ONLY_PADS == 0

        $display("--- 13) 스위치 모드: 스위치로 킥 1, 9번 칸, 패드는 무시");
        check_cond(dut.pad_mode === 1'b0); $display("켜면 스위치 모드");
        flip_switch(15); flip_switch(7);
        check_cond(dut.all_bits === {112'd0, 16'h0101}); $display("스위치로 킥 1, 9번 칸이 켜짐");
        nz_bd = 0; trig_total = 0;
        strike(0); strike(1);
        repeat (SAMPLE_DIV * 100) @(posedge clk);
        check_cond(trig_total == 0 && nz_bd == 0); $display("스위치 모드에서는 패드 1, 2를 쳐도 트리거 0개");
        check_led(16'b1000_0000_1000_0000);           // LED는 bd 악보 (1, 9번 칸)

        $display("--- 14) BTND 1초: 피에조 모드");
        long_press_d;
        check_cond(dut.pad_mode === 1'b1 && dut.sel_trk === 3'd0); $display("피에조 모드, 트랙은 bd 그대로 (길게 누르면 트랙이 바뀌지 않음)");
        check_display("bd P 120");
        check_led(16'b0000_0000_0000_0000);           // SW0이 올라가 있어 진단 표시. 정지, 패드 안 침: 모두 꺼짐
        nz_bd = 0; trig_seen = 8'd0;
        strike(0);
        repeat (SAMPLE_DIV * 100) @(posedge clk);
        check_cond(trig_seen === 8'b0000_0001 && nz_bd > 0 && dut.all_bits === {112'd0, 16'h0101}); $display("패드 1 = 킥 소리, 악보는 그대로");
        check_led(16'b1000_1000_0000_0000);           // LED15 = 패드 1 입력 신호, LED11 = 패드 1 타격
        trig_seen = 8'd0;
        strike(1); strike(2); strike(3);
        repeat (SAMPLE_DIV * 100) @(posedge clk);
        check_cond(trig_seen === 8'b0000_1110); $display("패드 2, 3, 4 = 스네어, 닫힌 하이햇, 열린 하이햇");
        check_led(16'b1111_1111_0000_0000);
        flip_switch(15); flip_switch(11);
        check_cond(dut.all_bits === {112'd0, 16'h0101}); $display("피에조 모드에서는 스위치를 젖혀도 악보 그대로");
        flip_switch(0);                                // SW0 내림: 기본 LED
        check_led(16'b1000_0000_1000_0000);           // 스위치 모드처럼 bd 악보 (1, 9번 칸)
        check_cond(dut.all_bits === {112'd0, 16'h0101}); $display("SW0을 내리면 LED가 16칸 악보로 돌아감, SW0을 젖혀도 악보 그대로");

        $display("--- 15) 피에조 모드에서 재생: 악보는 계속 연주, 친 패드는 가까운 칸에 기록");
        press_button(0);
        check_bar(16'b0000_0001_0000_0001, 16'd0, 16'd0, 16'd0, 120);
        wait_step(4'd4);
        check_led(16'b1000_1000_1000_0000);           // 16칸 악보 + 재생 위치(5번 칸 = LED11)
        flip_switch(0);                                // SW0 올림: 진단 표시
        check_cond(led[3:0] === 4'b0100); $display("SW0을 올리면 진단 표시, 박자 LED: 5번 칸(2박)에서 LED2");
        trig_seen = 8'd0;
        strike(1);                                     // 5번 칸 앞쪽 절반에 패드 2 (스네어)
        repeat (1000) @(posedge clk);
        check_cond(trig_seen === 8'b0000_0010 && dut.all_bits === {96'd0, 16'h0010, 16'h0101}); $display("재생 중 패드 2 = 스네어 소리, 앞쪽 절반에 쳐서 지금 칸(5번)에 기록");
        wait_step(4'd8);
        @(negedge clk);
        while (dut.half !== 1'b1) @(negedge clk);      // 9번 칸의 뒤쪽 절반
        repeat (1000) @(posedge clk);
        trig_seen = 8'd0;
        strike(2);                                     // 패드 3 (닫힌 하이햇)
        repeat (1000) @(posedge clk);
        check_cond(trig_seen === 8'b0000_0100 && dut.all_bits === {80'd0, 16'h0200, 16'h0010, 16'h0101}); $display("뒤쪽 절반에 친 닫힌 하이햇은 다음 칸(10번)에 기록");
        wait_step(4'd9);
        check_cond(dut.trig[2] === 1'b0); $display("방금 친 하이햇이 바로 다음 칸(10번)에서 한 번 더 울리지 않음");
        flip_switch(0);                                // SW0 내림: 16칸 악보
        check_bar(16'b0000_0001_0000_0001, 16'b0000_0000_0001_0000, 16'b0000_0010_0000_0000, 16'd0, 120);   // 다음 마디부터 반복
        press_button(0);                               // 정지
        check_cond(dut.playing === 1'b0 && led === 16'b1000_0000_1000_0000); $display("정지, LED = bd 악보 (1, 9번 칸)");

        $display("--- 16) r 트랙을 고르면 패드 1~4 = r1~r4");
        press_button(1); press_button(1); press_button(1);   // BTNU: bd -> r4 -> r3 -> r2
        check_display("r2 P 120");
        trig_seen = 8'd0;
        strike(0); strike(3);
        repeat (1000) @(posedge clk);
        check_cond(trig_seen === 8'b1001_0000 && dut.all_bits[127:64] === 64'd0); $display("패드 1 = r1, 패드 4 = r4 (녹음이 없으면 소리는 없음), 멈춰 있을 때 친 것은 기록하지 않음");

        $display("--- 17) 피에조 모드에서 녹음 모드");
        long_press;                                    // r2에서 BTNC 길게
        check_display("r2 P rEC");
        wait_listen;
        trig_total = 0;
        strike(1);
        repeat (MS_DIV * 2) @(posedge clk);
        check_cond(trig_total == 0 && dut.u_rec.st === 3'd3); $display("녹음 모드에서 치면 소리 없음, 녹음 대기는 그대로 (패드가 떨려도 녹음을 막지 않음)");
        long_press_d;
        check_cond(dut.pad_mode === 1'b1 && dut.rec_busy === 1'b1); $display("녹음 모드에서는 BTND를 길게 눌러도 모드가 바뀌지 않음");
        press_button(0);                               // 취소
        check_cond(dut.rec_busy === 1'b0 && dut.pad_mode === 1'b1); $display("녹음 모드 취소, 피에조 모드 그대로");

        $display("--- 18) BTND 1초: 다시 스위치 모드");
        long_press_d;
        check_cond(dut.pad_mode === 1'b0 && dut.sel_trk === 3'd5); $display("스위치 모드, 트랙 r2 그대로");
        check_display("r2   120");
        trig_total = 0;
        strike(3);
        repeat (1000) @(posedge clk);
        check_cond(trig_total == 0); $display("스위치 모드에서는 패드 무시");
        flip_switch(15);
        check_cond(dut.all_bits[95:80] === 16'h0001); $display("스위치로 다시 칸을 켬 (r2 1번 칸)");
        check_led(16'b1000_0000_0000_0000);
        press_button(2);                               // BTND 짧게: r2 -> r3
        check_cond(dut.sel_trk === 3'd6 && dut.pad_mode === 1'b0); $display("BTND 짧게 = 다음 트랙 (r2 -> r3), 모드는 그대로");

        $display("=== 끝: 오류 %0d개 ===", errors);
        $fclose(flog);
        $fclose(faud);
        $finish;
    end
endmodule
