`timescale 1ns / 1ps
// =============================================================
// 모듈 : led_view
// 기능 : LED 16개에 선택한 트랙의 16칸 악보를 보여준다 (스위치 모드의 LED 표시).
// 위치 : drum_top 안에 1개
// -------------------------------------------------------------
//   왼쪽 끝 LED15 = 1번 칸, 오른쪽 끝 LED0 = 16번 칸 (스위치 SW15~SW0과 같은 순서).
//   재생 중에는 지금 연주하는 칸을 반대로 표시해서(켜진 칸은 꺼지고, 꺼진 칸은 켜짐)
//   재생 위치가 움직이는 것이 보이게 한다.
// =============================================================
module led_view (
    input  wire        clk,         // 100MHz 시스템 클럭
    input  wire        rst,         // 동기 리셋
    input  wire [15:0] row_bits,    // 선택한 트랙의 16칸 (bit i = i+1번 칸)
    input  wire [3:0]  step,        // 지금 칸 0~15
    input  wire        playing,     // 재생 중
    output reg  [15:0] led          // LED 출력 (led[15] = 왼쪽 끝)
);
    integer k;

    always @(posedge clk) begin
        if (rst) begin
            led <= 16'd0;
        end else begin
            for (k = 0; k < 16; k = k + 1)
                led[15 - k] <= row_bits[k] ^ (playing && (step == k));   // 칸 k는 LED(15-k), 재생 위치는 뒤집음
        end
    end
endmodule
