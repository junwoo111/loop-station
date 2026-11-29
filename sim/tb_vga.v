`timescale 1ns / 1ps
// =============================================================
// 모듈 : tb_vga (시뮬레이션 전용, 합성하지 않음)
// 기능 : vga_sync + grid_draw 화면 테스트. 화면 2장을 파일로 저장해서 그림(PNG)으로 복원한다.
// 위치 : sim 폴더. 결과 vga_out.txt -> rebuild.py -> sim/vga_screen_*.png
// -------------------------------------------------------------
//   악보(테스트용으로 직접 지정): 킥 1·9·11, 스네어 5·13·16, 닫힌 하이햇 1~13 홀수,
//   열린 하이햇 15번 칸. 재생 중, 지금 5번 칸,
//   스네어 트랙 선택, 120 BPM.
//   2화면 동안 점마다 (색, HS, VS)를 vga_out.txt에 기록한다.
//   그림 복원은 동기 신호만 보고 하므로 동기와 색의 시점이 맞는지도 확인된다.
//   REC = 1, HAS = 4'b0101, SEL = 4 처럼 바꿔서 컴파일하면 녹음 모드 화면을 볼 수 있다
//   (iverilog -Ptb_vga.REC=1 -Ptb_vga.HAS=5 -Ptb_vga.SEL=4).
//   PM = 1 이면 피에조 모드 화면 (iverilog -Ptb_vga.PM=1 -Ptb_vga.FL=1).
// =============================================================
module tb_vga;
    parameter       REC = 0;        // 1 = 녹음 모드 ("REC" 표시)
    parameter [3:0] HAS = 4'b0000;  // 소리가 들어 있는 녹음 트랙 r4~r1 (없는 트랙은 이름이 흐림)
    parameter [2:0] SEL = 3'd1;     // 고른 트랙
    parameter [7:0] FL  = 8'h00;    // 패드로 방금 친 트랙
    parameter       PM  = 0;        // 1 = 피에조 모드

    reg clk = 1'b0;
    always #5 clk = ~clk;                  // 100MHz

    reg rst = 1'b1;

    wire       pix_en, video_on, hs, vs;
    wire [9:0] hcnt, vcnt;
    wire [3:0] r, g, b;

    wire [15:0] p_bd = 16'b0000_0101_0000_0001;   // 1, 9, 11번 칸
    wire [15:0] p_sd = 16'b1001_0000_0001_0000;   // 5, 13, 16번 칸
    wire [15:0] p_ch = 16'b0001_0101_0101_0101;   // 1~13번 홀수 칸
    wire [15:0] p_oh = 16'b0100_0000_0000_0000;   // 15번 칸
    wire [15:0] p_r1 = 16'b0010_0010_0010_0010;   // 녹음 트랙 r1: 2, 6, 10, 14번 칸

    vga_sync u_vga (
        .clk(clk), .rst(rst), .pix_en(pix_en), .hcnt(hcnt), .vcnt(vcnt),
        .video_on(video_on), .vga_hs(hs), .vga_vs(vs)
    );
    grid_draw u_grid (
        .clk(clk), .rst(rst), .pix_en(pix_en), .hcnt(hcnt), .vcnt(vcnt), .video_on(video_on),
        .all_bits({16'h0000, 16'h8080, 16'h0000, p_r1, p_oh, p_ch, p_sd, p_bd}), .step(4'd4),
        .playing(REC == 0), .sel_trk(SEL),
        .bpm(8'd120), .rec_on(REC != 0), .has_smp(HAS), .flash(FL), .pad_mode(PM != 0),
        .vga_r(r), .vga_g(g), .vga_b(b)
    );

    integer f;
    reg     pix_d = 1'b0;
    always @(posedge clk) begin
        pix_d <= pix_en;
        if (pix_d)                                          // 출력이 바뀐 다음 클럭에 점 하나 기록
            $fwrite(f, "%h%h%h %b %b\n", r, g, b, hs, vs);  // 색(RGB 3자리) HS VS
    end

    initial begin
        f = $fopen("vga_out.txt", "w");
        repeat (20) @(posedge clk);
        rst = 1'b0;
        repeat (2 * 800 * 525 * 4) @(posedge clk);
        $fclose(f);
        $finish;
    end
endmodule
