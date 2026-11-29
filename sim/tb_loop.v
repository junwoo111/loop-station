`timescale 1ns / 1ps
// =============================================================
// 모듈 : tb_loop (시뮬레이션 전용, 합성하지 않음)
// 기능 : sampler 단위 테스트. r1, r2(각 4초 루프)의 저장·재생 규칙과 r3, r4를 막은 것을 확인한다.
// 위치 : sim 폴더. 실행: iverilog -g2005 -o tb_loop.vvp sim/tb_loop.v sampler.v && vvp -n tb_loop.vvp
// -------------------------------------------------------------
//   샘플 개수는 실제와 같고(트랙마다 100,000개) 샘플 간격만 2,000 -> 20클럭으로 줄였다.
//   마이크 대신 톱니파(n x 3, -8192 ~ 8191)를 넣고, 저장된 값을 직접 계산한 값과 비교한다.
//    1) r1 녹음: 마이크 2개의 평균이 100,000개 저장됨 (끝 256개는 페이드아웃), 녹음 직후 미리듣기
//    2) loop_cut으로 r1 멈춤
//    3) r2 녹음: 100,000번지부터 저장, r1 영역은 그대로
//    4) r1 재생 길이 = 200,000샘플 (4초), 같은 값을 2번씩, 출력이 저장값과 일치
//    5) 재생 중 다시 치면 무시, 끝나기 0.1초 안에 치면 처음부터 (앞 소리는 줄이며 멈춤)
//    6) r2도 같은 규칙, r1과 r2가 같이 소리 남, loop_cut이면 둘 다 멈춤
//    7) r3, r4: 녹음 시작이 와도 저장하지 않고 바로 끝, 쳐도 소리 없음
//    8) r1 지우기
// =============================================================
module tb_loop;
    localparam DIV    = 20;       // 샘플 간격 (보드는 2,000클럭, 여기서는 20클럭으로 줄임)
    localparam LOOP   = 100000;   // r1, r2 길이: 실제와 같은 100,000개 (25kHz로 4초)
    localparam MARGIN = 2500;     // 끝나기 0.1초(2,500개) 안에서 치면 처음부터 다시

    reg clk = 1'b0;
    always #5 clk = ~clk;                       // 100MHz

    reg rst = 1'b1;
    reg [5:0] div = 6'd0;
    reg sample_en = 1'b0, mic_en = 1'b0;
    always @(posedge clk) begin
        div       <= (div == DIV - 1) ? 6'd0 : div + 6'd1;
        sample_en <= (div == 6'd0);
        mic_en    <= (div == 6'd10);
    end

    // 마이크: 톱니파, 지난 값을 모두 기록해 둠
    reg signed [15:0] mic = 16'sd0;
    integer mev = 0;                            // 지금까지 들어간 마이크 샘플 수
    reg signed [15:0] hist [0:600000];
    always @(posedge clk) begin
        if (mic_en) begin
            hist[mev] = mic;
            mev = mev + 1;
            mic <= ((mev * 3) % 16384) - 8192;
        end
    end

    reg        rec_start = 1'b0, erase = 1'b0, loop_cut = 1'b0;
    reg  [1:0] rec_slot = 2'd0, erase_slot = 2'd0;
    reg  [3:0] trig = 4'd0;
    wire       rec_done;
    wire [3:0] has_smp;
    wire signed [12:0] wav;

    sampler #(.LOOP_LEN(LOOP), .LOOP_MARGIN(MARGIN)) dut (
        .clk(clk), .rst(rst), .sample_en(sample_en), .mic(mic), .mic_en(mic_en),
        .rec_start(rec_start), .rec_slot(rec_slot), .rec_done(rec_done),
        .erase(erase), .erase_slot(erase_slot), .trig(trig), .loop_cut(loop_cut),
        .has_smp(has_smp), .wav(wav)
    );

    integer errors = 0;
    task check;
        input ok;
        begin
            if (ok === 1'b1) $write("[PASS] ");
            else begin $write("[FAIL] "); errors = errors + 1; end
        end
    endtask

    task pulse_trig;
        input [3:0] m;
        begin
            @(negedge clk); trig = m; @(negedge clk); trig = 4'd0;
        end
    endtask

    task pulse_cut;
        begin
            @(negedge clk); loop_cut = 1'b1; @(negedge clk); loop_cut = 1'b0;
        end
    endtask

    task wait_samples;
        input integer n;
        integer i;
        begin
            for (i = 0; i < n; i = i + 1) @(posedge sample_en);
        end
    endtask

    // 녹음 시작 뒤 첫 dly_v가 몇 번째 마이크 샘플인지 기록
    integer first = -1;
    always @(posedge clk) begin
        if (dut.rec_on && dut.dly_v && first < 0)
            first = mev - 1;
    end

    task record;
        input [1:0] slot;
        begin
            first = -1;
            @(negedge clk); rec_slot = slot; rec_start = 1'b1;
            @(negedge clk); rec_start = 1'b0;
            @(posedge rec_done);
            @(negedge clk);
        end
    endtask

    // 기대값: 지연 메모리(512샘플)를 지난 값 2개의 평균, 끝 256개 페이드아웃
    function integer expect_val;
        input integer i, f;
        integer a, b, avg, left, g, p;
        begin
            a = (f + 2 * i - 512 >= 0) ? hist[f + 2 * i - 512] : 0;
            b = (f + 2 * i + 1 - 512 >= 0) ? hist[f + 2 * i + 1 - 512] : 0;
            avg = (a + b) >>> 1;
            left = LOOP - 1 - i;
            g = (left < 256) ? left : 256;
            p = avg * g;
            expect_val = (p >>> 8) & 16'hFFFF;
        end
    endfunction

    // 재생기 하나만 소리 낼 때의 출력: 저장값 x 2^g / 16 (12비트에서 자름), 그 50%
    function signed [12:0] out_of;
        input [15:0] q;
        input [3:0]  g;
        integer x;
        begin
            x = $signed(q);
            x = (x <<< g) >>> 4;
            if (x > 2047) x = 2047;
            if (x < -2048) x = -2048;
            out_of = x >>> 1;
        end
    endfunction

    function integer region_sum;
        input integer base;
        integer j, acc;
        begin
            acc = 0;
            for (j = 0; j < LOOP; j = j + 1) acc = acc + dut.mem[base + j];
            region_sum = acc;
        end
    endfunction

    integer i, bad, sum1, sum2, cnt, v0, c0, t, pairs_a, pairs_b, off, best, m;
    reg signed [12:0] wbuf [0:2047];

    initial begin
        repeat (30) @(posedge clk);
        rst = 1'b0;
        wait_samples(700);                       // 지연 메모리를 채움

        $display("--- 1) r1 녹음 (4초, 25kHz)");
        record(2'd0);
        bad = 0;
        for (i = 0; i < LOOP; i = i + 1)
            if (dut.mem[i] !== expect_val(i, first)) begin
                if (bad < 3) $display("       r1[%0d] = %0d, 기대 %0d", i, dut.mem[i], expect_val(i, first));
                bad = bad + 1;
            end
        check(bad == 0 && has_smp === 4'b0001); $display("r1에 마이크 2개 평균 100,000개 저장, 끝 256개 페이드아웃 (틀린 값 %0d개)", bad);
        sum1 = region_sum(0);
        repeat (4) @(posedge clk); #1;
        check(dut.act[0] | dut.act[1]); $display("녹음 직후 r1 미리듣기 시작");

        $display("--- 2) loop_cut: r1 멈춤");
        pulse_cut;
        check(dut.fade[0] == 8'd255 || dut.fade[1] == 8'd255); $display("재생/정지가 바뀌면 r1이 줄어들기 시작");
        wait_samples(300);
        check(dut.act[1:0] === 2'b00); $display("256샘플 뒤 r1 멈춤");

        $display("--- 3) r2 녹음 (4초, 25kHz)");
        record(2'd1);
        bad = 0;
        for (i = 0; i < LOOP; i = i + 1)
            if (dut.mem[LOOP + i] !== expect_val(i, first)) bad = bad + 1;
        check(bad == 0 && region_sum(0) == sum1 && has_smp === 4'b0011);
        $display("r2는 %0d번지부터 100,000개 저장, r1 영역은 그대로 (틀린 값 %0d개)", LOOP, bad);
        sum2 = region_sum(LOOP);
        pulse_cut;                               // r2 미리듣기 멈춤
        wait_samples(300);

        $display("--- 4) r1 재생 길이와 25kHz 출력");
        pulse_trig(4'b0001);
        v0 = {1'b0, dut.cur[0]};
        for (i = 0; i < 2048; i = i + 1) begin
            @(posedge sample_en); #1;
            wbuf[i] = wav;
        end
        cnt = 2048;
        while (dut.act[v0] === 1'b1 && cnt < 210000) begin
            @(posedge sample_en); cnt = cnt + 1;
        end
        check(cnt >= 199990 && cnt <= 200010); $display("r1 한 번 재생 = %0d샘플 (200,000 = 4초)", cnt);
        pairs_a = 0; pairs_b = 0;
        for (i = 16; i < 2046; i = i + 2) begin
            if (wbuf[i] === wbuf[i + 1]) pairs_a = pairs_a + 1;
            if (wbuf[i + 1] === wbuf[i + 2]) pairs_b = pairs_b + 1;
        end
        check(pairs_a == 1015 || pairs_b == 1015); $display("같은 값을 2번씩 내보냄 (짝 맞음 %0d / %0d)", pairs_a, pairs_b);
        best = 0;
        for (off = 0; off < 6; off = off + 1) begin
            m = 0;
            for (i = 16; i < 2048; i = i + 1)
                if (wbuf[i] === out_of(dut.mem[(i - off) >> 1], dut.gain0)) m = m + 1;
            if (m > best) best = m;
        end
        check(best == 2032); $display("출력이 저장값(배율 %0d)과 일치: %0d / 2032샘플", dut.gain0, best);

        $display("--- 5) 재생 중 다시 치기 (r1)");
        pulse_trig(4'b0001);
        v0 = {1'b0, dut.cur[0]};
        c0 = dut.cur[0];
        wait_samples(50000);                     // 1초 뒤
        pulse_trig(4'b0001);
        check(dut.cur[0] == c0 && dut.act[v0] === 1'b1 && dut.fade[v0] == 8'd0); $display("1초 지점에서 다시 치면 무시 (위치 %0d)", dut.pos[v0]);
        wait_samples(2 * (LOOP - MARGIN) - 50000 + 400);   // 끝나기 0.1초 안쪽
        t = dut.pos[v0];
        pulse_trig(4'b0001);
        check(dut.cur[0] != c0 && dut.act[{1'b0, ~c0[0]}] === 1'b1 && dut.pos[{1'b0, ~c0[0]}] < 3 && dut.fade[v0] == 8'd255);
        $display("끝나기 0.1초 안(위치 %0d)에서 치면 처음부터, 앞 소리는 줄이며 멈춤", t);

        $display("--- 6) r2도 루프 규칙, r1과 같이 재생, loop_cut이면 둘 다 멈춤");
        pulse_trig(4'b0010);
        c0 = dut.cur[1];
        wait_samples(20000);
        pulse_trig(4'b0010);
        check(dut.cur[1] == c0 && dut.act[{1'b1, c0[0]}] === 1'b1); $display("r2도 재생 중 다시 치면 무시");
        check((dut.act[1:0] != 2'b00) && (dut.act[3:2] != 2'b00) && wav !== 13'sd0); $display("r1과 r2가 같이 소리 남");
        pulse_cut;
        wait_samples(300);
        check(dut.act === 4'b0000); $display("재생/정지가 바뀌면 r1, r2 둘 다 멈춤");

        $display("--- 7) r3, r4는 쓰지 않음");
        @(negedge clk); rec_slot = 2'd3; rec_start = 1'b1;
        @(negedge clk); rec_start = 1'b0;
        repeat (3) @(posedge clk); #1;
        check(dut.rec_on === 1'b0 && has_smp === 4'b0011); $display("r4 녹음 시작이 와도 저장하지 않음 (rec_done 바로 냄)");
        pulse_trig(4'b1100);
        wait_samples(10);
        check(dut.act === 4'b0000 && region_sum(0) == sum1 && region_sum(LOOP) == sum2); $display("r3, r4는 쳐도 소리 없음, r1·r2 녹음은 그대로");

        $display("--- 8) r1 지우기");
        @(negedge clk); erase_slot = 2'd0; erase = 1'b1; @(negedge clk); erase = 1'b0;
        check(has_smp === 4'b0010); $display("r1 녹음 지움, r2는 그대로");
        pulse_trig(4'b0001);
        wait_samples(400);
        check(dut.act[1:0] === 2'b00); $display("지운 r1은 쳐도 소리 없음");

        $display("=== 루프 샘플러 테스트: 오류 %0d개 ===", errors);
        $finish;
    end

endmodule
