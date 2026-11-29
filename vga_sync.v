`timescale 1ns / 1ps
// =============================================================
// 모듈 : vga_sync
// 기능 : VGA 640x480 @60Hz 화면 타이밍 (지금 그릴 점의 위치와 동기 신호)을 만든다.
// 위치 : drum_top 안에 1개 (vga_sync -> grid_draw가 점마다 색을 정함 -> VGA 핀)
// -------------------------------------------------------------
//   100MHz 시스템 클럭에서 4클럭마다 1클럭짜리 pix_en(25MHz)을 만들고,
//   pix_en마다 화면을 한 점씩 훑는다. 나눈 클럭은 쓰지 않는다 (모든 회로가 clk 하나로 동작).
//
//   한 줄   = 보이는 640 + 앞 여백 16 + 동기 96 + 뒤 여백 48 = 800점
//   한 화면 = 보이는 480 + 앞 여백 10 + 동기  2 + 뒤 여백 33 = 525줄
//   25MHz / (800 x 525) = 약 59.5Hz (모니터는 60Hz로 인식)
//
//   vga_hs, vga_vs는 grid_draw의 색 출력과 같은 순간에 바뀌도록
//   지금 점(hcnt, vcnt)을 기준으로 pix_en에 맞춰 레지스터로 내보낸다. (0일 때 동기)
// =============================================================
module vga_sync (
    input  wire       clk,        // 100MHz 시스템 클럭
    input  wire       rst,        // 동기 리셋
    output reg        pix_en,     // 25MHz 픽셀 enable (4클럭에 1번, 1클럭 길이)
    output reg  [9:0] hcnt,       // 가로 위치 0~799 (0~639가 보이는 영역)
    output reg  [9:0] vcnt,       // 세로 위치 0~524 (0~479가 보이는 영역)
    output wire       video_on,   // 보이는 영역(640x480)이면 1
    output reg        vga_hs,     // 수평 동기 (0 = 동기) -> VGA_HS 핀
    output reg        vga_vs      // 수직 동기 (0 = 동기) -> VGA_VS 핀
);
    localparam H_VIS = 640, H_FP = 16, H_SYNC = 96, H_TOT = 800;   // 가로 타이밍 (점)
    localparam V_VIS = 480, V_FP = 10, V_SYNC = 2,  V_TOT = 525;   // 세로 타이밍 (줄)

    reg [1:0] div;                // 0~3 반복 카운터 (pix_en 만들기)

    assign video_on = (hcnt < H_VIS) && (vcnt < V_VIS);     // 여백과 동기 구간에서는 검은색

    always @(posedge clk) begin
        if (rst) begin
            div    <= 2'd0;
            pix_en <= 1'b0;
            hcnt   <= 10'd0;
            vcnt   <= 10'd0;
            vga_hs <= 1'b1;
            vga_vs <= 1'b1;
        end else begin
            div    <= div + 2'd1;
            pix_en <= (div == 2'd3);                         // 4클럭마다 1번
            if (pix_en) begin                                // 점 하나마다:
                vga_hs <= ~((hcnt >= H_VIS + H_FP) && (hcnt < H_VIS + H_FP + H_SYNC));   // 656~751점에서 0
                vga_vs <= ~((vcnt >= V_VIS + V_FP) && (vcnt < V_VIS + V_FP + V_SYNC));   // 490~491줄에서 0
                if (hcnt == H_TOT - 1) begin                 // 줄 끝: 다음 줄 처음으로
                    hcnt <= 10'd0;
                    vcnt <= (vcnt == V_TOT - 1) ? 10'd0 : vcnt + 10'd1;   // 화면 끝이면 맨 위로
                end else begin
                    hcnt <= hcnt + 10'd1;                    // 다음 점
                end
            end
        end
    end
endmodule
