`timescale 1ns / 1ps
// =============================================================
// 모듈 : sw_edge
// 기능 : 스위치 16개 중 젖혀진(값이 바뀐) 스위치를 찾아 1클럭 펄스(toggle)로 알린다.
// 위치 : drum_top 안에 1개 (sw_edge -> pattern_mem)
// -------------------------------------------------------------
//   스위치의 위치(0/1)가 아니라 '변화'를 본다. 그래서 트랙을 바꿔도 스위치 모양과
//   상관없이 어느 방향으로든 젖히기만 하면 그 칸이 켜지거나 꺼진다.
//   1ms마다 지난 값과 비교해서 스위치 떨림(바운스)을 줄인다.
//   켠 직후 첫 비교는 건너뛰므로, 스위치가 올라간 채로 켜도 칸이 켜지지 않는다.
//   칸 번호: 왼쪽 끝 SW15 = 1번 칸(bit 0), 오른쪽 끝 SW0 = 16번 칸(bit 15)
// =============================================================
module sw_edge (
    input  wire        clk,       // 100MHz 시스템 클럭
    input  wire        rst,       // 동기 리셋
    input  wire        ms_en,     // 1kHz enable (1ms마다 비교)
    input  wire [15:0] sw_raw,    // 보드 스위치 SW[15:0] (비동기)
    output reg  [15:0] toggle     // bit i = (i+1)번 칸 스위치가 젖혀짐 (1클럭 펄스)
);
    reg [15:0] s1, s2, prev;      // s1, s2 = 2단 동기화, prev = 1ms 전 값
    reg        ready;             // 첫 비교를 건너뛰었으면 1

    function [15:0] rev16;        // 비트 순서 뒤집기 (SW15를 bit 0으로)
        input [15:0] x;
        integer k;
        begin
            for (k = 0; k < 16; k = k + 1)
                rev16[k] = x[15 - k];
        end
    endfunction

    always @(posedge clk) begin
        s1 <= sw_raw;             // 2단 동기화 (비동기 입력을 클럭에 맞춤)
        s2 <= s1;
        if (rst) begin
            prev   <= 16'd0;
            ready  <= 1'b0;
            toggle <= 16'd0;
        end else begin
            toggle <= 16'd0;
            if (ms_en) begin      // 1ms마다 비교해서 스위치 떨림을 줄인다
                prev  <= s2;
                ready <= 1'b1;    // 리셋 직후 첫 비교는 건너뜀
                if (ready)
                    toggle <= rev16(s2 ^ prev);   // 지난 값과 다른 비트 = 젖혀진 스위치
            end
        end
    end
endmodule
