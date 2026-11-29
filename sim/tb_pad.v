`timescale 1ns / 1ps
// =============================================================
// 모듈 : tb_pad (시뮬레이션 전용, 합성하지 않음)
// 기능 : 피에조 패드 단위 테스트 (pad_ctrl + pad_in 4개). 결과는 [PASS]/[FAIL] 줄로 출력한다.
// 위치 : sim 폴더. 실행: iverilog -g2005 -o tb_pad.vvp sim/tb_pad.v pad_ctrl.v pad_in.v && vvp tb_pad.vvp
// -------------------------------------------------------------
//   모든 시간을 실제보다 100배 빠르게 돌린다.
//   (1ms -> 1,000클럭, 패드 잡음 기준 10µs -> 10클럭)
//   그래서 이 테스트에서 1클럭은 실제 1µs에 해당한다.
//
//   비교기 출력 모델: 3µs짜리 잡음 하나, 그다음 떨림이 섞인 약 2ms짜리 펄스
//   1) 회로를 꽂지 않아 핀이 1에 머물면 타격은 없고, 진단 LED(raw_seen)는 계속 켜짐
//   2) 합성음 묶음: 잡음 무시, 떨림이 있어도 한 번, 패드 1~4 = BD SD CH OH, 30ms 안의 두 번째 타격 무시
//   3) 두 패드를 같은 순간에 치면 한 클럭에 두 소리
//   4) 녹음한 소리 묶음: 패드 1~4 = r1~r4
//   5) enable = 0 (스위치 모드 또는 녹음 모드): 소리와 화면 표시 없음, any_hit와 진단 LED는 나옴
//   6) 진단 LED는 0.1초, 화면 표시는 0.12초 뒤 꺼짐
//   7) 회로 없이 점퍼로 핀을 GND에 댔다 떼기: 떼는 순간 한 번만 침
//   8) 세게 쳐서 60ms 동안 떨림 (0.5ms마다 0.1ms씩 1): 한 번만 침, 떨림이 멈춘 뒤에는 다시 받음
// =============================================================
module tb_pad;
    reg clk = 1'b0;
    always #5 clk = ~clk;                   // 100MHz

    reg        rst = 1'b1;
    reg [9:0]  ms_div = 10'd0;
    reg        ms_en  = 1'b0;               // 1,000클럭마다 1번 (이 테스트의 '1ms')
    always @(posedge clk) begin
        ms_en  <= (ms_div == 10'd999);
        ms_div <= (ms_div == 10'd999) ? 10'd0 : ms_div + 10'd1;
    end

    reg  [3:0] pad    = 4'b0001;        // 패드 1은 회로를 안 꽂은 상태(풀업으로 1)에서 시작
    reg        bank   = 1'b0;
    reg        enable = 1'b1;
    wire [7:0] pad_trig, flash;
    wire [3:0] raw_seen, hit_seen;
    wire       any_hit;

    pad_ctrl #(.MIN_HI(10)) u_pad (
        .clk(clk), .rst(rst), .ms_en(ms_en), .pad_raw(pad), .bank(bank), .enable(enable),
        .pad_trig(pad_trig), .any_hit(any_hit), .flash(flash),
        .raw_seen(raw_seen), .hit_seen(hit_seen)
    );

    // ---------- 기록 ----------
    integer errors = 0;
    integer n_trk [0:7];               // 트랙별 패드 트리거 수
    integer n_evt = 0;                 // pad_trig가 0이 아닌 클럭 수
    integer n_any = 0;
    integer t_rise = 0, t_trig = 0, cyc = 0, k;
    reg [7:0] last_trig = 8'd0;
    initial for (k = 0; k < 8; k = k + 1) n_trk[k] = 0;
    always @(negedge clk) begin
        cyc = cyc + 1;
        if (pad_trig != 8'd0) begin
            n_evt = n_evt + 1;
            last_trig = pad_trig;
            t_trig = cyc;
        end
        for (k = 0; k < 8; k = k + 1)
            if (pad_trig[k]) n_trk[k] = n_trk[k] + 1;
        if (any_hit) n_any = n_any + 1;
    end

    task check;                        // 조건 확인 (설명은 바로 뒤 $display가 이어서 찍음)
        input ok;                      // 1이면 PASS
        begin
            if (ok === 1'b1) $write("[PASS] ");
            else begin $write("[FAIL] "); errors = errors + 1; end
        end
    endtask

    task wait_us;                      // 1클럭 = 실제 1µs
        input integer n;               // 기다릴 시간 (µs = 클럭 수)
        begin repeat (n) @(posedge clk); end
    endtask

    // 비교기 출력 한 번 (잡음 + 떨림 섞인 펄스), 끝난 뒤 0. m = 칠 패드들 (비트마다)
    task strike_mask;
        input [3:0] m;                 // 칠 패드들 (bit k = 패드 k+1)
        begin
            pad = pad | m; wait_us(3);    pad = pad & ~m; wait_us(40);     // 3µs 잡음
            t_rise = cyc;
            pad = pad | m; wait_us(300);  pad = pad & ~m; wait_us(50);     // 떨림
            pad = pad | m; wait_us(1500); pad = pad & ~m; wait_us(100);
            pad = pad | m; wait_us(200);  pad = pad & ~m;
        end
    endtask

    task strike;                       // 패드 하나 치기
        input integer p;               // 패드 번호 0~3 (= 패드 1~4)
        begin strike_mask(4'b0001 << p); end
    endtask

    integer e0, a0, c;
    initial begin
        repeat (20) @(posedge clk);
        rst = 1'b0;

        $display("--- 1) 회로를 안 꽂은 핀 (1에 머묾)");
        wait_us(50000);
        check(n_evt == 0 && n_any == 0); $display("50ms 동안 타격 0개");
        check(raw_seen === 4'b0001 && hit_seen === 4'b0000); $display("진단 LED: 패드 1 입력 신호가 계속 켜짐 (raw_seen = %b)", raw_seen);
        pad[0] = 1'b0;
        wait_us(110000);
        check(raw_seen === 4'b0000); $display("핀이 0이 되고 0.1초 뒤 진단 LED 꺼짐");

        $display("--- 2) 합성음 묶음 (bank 0)");
        pad[0] = 1'b1; wait_us(3); pad[0] = 1'b0; wait_us(1000);
        check(n_evt == 0 && raw_seen === 4'b0001 && hit_seen === 4'b0000); $display("3µs 잡음: 소리 없음, 입력 신호 LED만 켜짐");
        wait_us(110000);
        strike(0);
        wait_us(5000);
        check(n_evt == 1 && last_trig === 8'b0000_0001); $display("패드 1 = 킥, 떨림이 있어도 한 번만 침 (트리거 %0d개)", n_evt);
        check(t_trig - t_rise < 20); $display("비교기 출력이 올라간 뒤 %0dµs 만에 소리 시작 신호", t_trig - t_rise);
        check(flash === 8'b0000_0001 && hit_seen === 4'b0001 && raw_seen === 4'b0001); $display("화면 표시 flash = %b, 진단 LED 신호 %b 타격 %b", flash, raw_seen, hit_seen);
        wait_us(5000);
        strike(0);                                   // 첫 타격 뒤 약 12ms
        wait_us(5000);
        check(n_evt == 1); $display("30ms 안의 두 번째 타격은 무시");
        wait_us(30000);
        strike(0);                                   // 첫 타격 뒤 약 50ms
        wait_us(5000);
        check(n_evt == 2 && last_trig === 8'b0000_0001); $display("40ms 넘게 지난 뒤에는 다시 받음");
        e0 = n_evt;
        strike(1); wait_us(5000);
        check(n_evt == e0 + 1 && last_trig === 8'b0000_0010); $display("패드 2 = 스네어");
        strike(2); wait_us(5000);
        check(n_evt == e0 + 2 && last_trig === 8'b0000_0100); $display("패드 3 = 닫힌 하이햇");
        strike(3); wait_us(5000);
        check(n_evt == e0 + 3 && last_trig === 8'b0000_1000); $display("패드 4 = 열린 하이햇");
        check(hit_seen === 4'b1111); $display("진단 LED: 네 패드 모두 타격 인정 (%b)", hit_seen);

        $display("--- 3) 두 패드를 같은 순간에");
        wait_us(40000);
        e0 = n_evt;
        strike_mask(4'b0101);
        wait_us(5000);
        check(n_evt == e0 + 1 && last_trig === 8'b0000_0101); $display("패드 1, 3을 같이 치면 한 클럭에 킥 + 닫힌 하이햇 (%b)", last_trig);

        $display("--- 4) 녹음한 소리 묶음 (bank 1: r1~r4를 고른 상태)");
        bank = 1'b1;
        wait_us(40000);
        e0 = n_evt;
        strike(0); wait_us(5000);
        check(last_trig === 8'b0001_0000); $display("패드 1 = r1");
        strike(1); wait_us(5000);
        check(last_trig === 8'b0010_0000); $display("패드 2 = r2");
        strike(2); wait_us(5000);
        check(last_trig === 8'b0100_0000); $display("패드 3 = r3");
        strike(3); wait_us(5000);
        check(last_trig === 8'b1000_0000 && n_evt == e0 + 4); $display("패드 4 = r4");
        bank = 1'b0;

        $display("--- 5) enable = 0 (스위치 모드 또는 녹음 모드)");
        wait_us(150000);                             // 진단 LED와 화면 표시가 모두 꺼질 때까지
        check(raw_seen === 4'd0 && hit_seen === 4'd0 && flash === 8'd0); $display("0.15초 동안 안 치면 진단 LED와 화면 표시 모두 꺼짐");
        enable = 1'b0; e0 = n_evt; a0 = n_any;
        strike(1); wait_us(5000);
        check(n_evt == e0 && n_any == a0 + 1); $display("소리 없음, any_hit만 나옴");
        check(flash === 8'd0 && hit_seen === 4'b0010 && raw_seen === 4'b0010); $display("화면 표시 없음, 진단 LED는 켜짐 (신호 %b 타격 %b)", raw_seen, hit_seen);
        enable = 1'b1;

        $display("--- 6) 진단 LED 시간");
        wait_us(90000);
        check(hit_seen === 4'b0010); $display("타격 뒤 약 95ms: 아직 켜짐");
        wait_us(10000);
        check(hit_seen === 4'b0000 && raw_seen === 4'b0000); $display("타격 뒤 약 105ms: 꺼짐");

        $display("--- 7) 회로 없이 점퍼로 확인: 핀(풀업으로 1)을 GND에 댔다 떼기");
        pad[2] = 1'b1;                               // 패드 3 회로를 뺀 상태
        wait_us(50000);
        e0 = n_evt;
        for (c = 0; c < 25; c = c + 1) begin         // 댈 때 접점 떨림 0.5ms
            pad[2] = 1'b0; wait_us(10); pad[2] = 1'b1; wait_us(10);
        end
        pad[2] = 1'b0; wait_us(20000);               // 20ms 동안 GND에 댐
        check(n_evt == e0); $display("대고 있는 동안 소리 없음");
        for (c = 0; c < 25; c = c + 1) begin         // 뗄 때 접점 떨림 0.3ms (6µs씩)
            pad[2] = 1'b1; wait_us(6); pad[2] = 1'b0; wait_us(6);
        end
        pad[2] = 1'b1; wait_us(50000);
        check(n_evt == e0 + 1 && last_trig === 8'b0000_0100); $display("떼는 순간 한 번만 침 (패드 3 = 닫힌 하이햇)");

        $display("--- 8) 30ms보다 길게 떨리는 타격 (0.5ms마다 0.1ms씩 1, 60ms 동안)");
        wait_us(50000);
        e0 = n_evt;
        for (c = 0; c < 120; c = c + 1) begin
            pad[1] = 1'b1; wait_us(100); pad[1] = 1'b0; wait_us(400);
        end
        wait_us(10000);
        check(n_evt == e0 + 1 && last_trig === 8'b0000_0010); $display("60ms 동안 떨려도 한 번만 침 (트리거 %0d개)", n_evt - e0);
        strike(1); wait_us(5000);
        check(n_evt == e0 + 2); $display("떨림이 멈추고 5ms 넘게 지난 뒤에는 다시 받음");

        $display("=== 패드 테스트: 오류 %0d개 ===", errors);
        $finish;
    end
endmodule
