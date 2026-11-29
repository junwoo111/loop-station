`timescale 1ns / 1ps
// =============================================================
// 모듈 : drum_top
// 기능 : 드럼머신 DRUM-8의 최상위 모듈. 보드 핀과 모든 하위 모듈을 연결한다.
// 위치 : 최상위 (Nexys A7-100T, 핀 배치는 nexys4ddr_drum.xdc)
// -------------------------------------------------------------
//   8트랙 x 16스텝
//     트랙 0~3: 합성음 (킥, 스네어, 닫힌 하이햇, 열린 하이햇)
//     트랙 4~7: 보드 마이크로 녹음한 소리. r1, r2 = 각 4초 루프 (리프를 통째로), r3, r4 = 쓰지 않음
//   모드 2개 (BTND를 1초 누르면 바뀜, 켜면 스위치 모드)
//     스위치 모드 : 스위치로 칸을 켜고 끈다. 피에조 패드는 무시한다.
//     피에조 모드 : 피에조 패드 4개(LM393 출력, Pmod JA1~JA4)를 치면 바로 소리가 난다.
//                   스위치를 젖혀도 악보는 그대로다. 재생 중이면 악보도 계속 연주되고,
//                   재생 중에 친 패드는 가까운 칸에 기록되어 다음 마디부터 반복된다.
//                   LED는 스위치 모드와 같다 (16칸 + 재생 위치). SW0을 올리면 패드 진단 표시
//                   (왼쪽 4개 = 입력 신호, 그다음 4개 = 인정된 타격, 오른쪽 4개 = 박자)
//
//   신호 흐름:
//     버튼   -> btn_ctrl -> ui_ctrl (트랙, BPM, 재생, 모드)
//     스위치 -> sw_edge -> pattern_mem (악보) -> step_seq (칸이 바뀔 때 켜진 트랙에 trig)
//     패드   -> pad_ctrl (바로 trig)
//     마이크 -> mic_pdm -> rec_ctrl (언제 녹음할지) -> sampler (저장, 재생)
//     trig   -> voice_drum, voice_snare, voice_hat x2, sampler -> mixer -> pwm_dac -> 오디오 잭
//     표시   -> seg7_ctrl (7세그), led_view (LED), vga_sync + grid_draw (모니터)
//
//   모든 always 블록은 시스템 클럭(100MHz) 하나만 사용하고,
//   느린 동작은 1클럭짜리 enable 펄스로 처리한다 (tick_gen: 50kHz 샘플, 1kHz).
// =============================================================
module drum_top #(
    parameter        SAMPLE_DIV = 2000,           // 100MHz / 2000 = 50kHz (소리 샘플)
    parameter        MS_DIV     = 100000,         // 100MHz / 100000 = 1kHz (버튼, 7세그)
    parameter [31:0] STEP_T     = 32'd1500000000, // 100MHz x 60초 / 4 (16분음표 = STEP_T / BPM 클럭)
    parameter        PDM_DIV    = 40,             // 100MHz / 40 = 2.5MHz (마이크 클럭)
    parameter        CIC_R      = 50,             // 2.5MHz / 50 = 50kHz (마이크 샘플)
    parameter        CIC_SHIFT  = 8,              // 마이크 값을 16비트로 줄이는 자리 이동
    parameter        LOOP_LEN   = 100000,         // r1, r2 녹음 길이 (25kHz 샘플). 100,000 = 4초
    parameter        PAD_MIN_HI = 1000            // 패드 입력이 1로 이어져야 하는 클럭 수 (10µs)
)(
    input  wire        CLK100MHZ,         // 100MHz 보드 클럭
    input  wire        CPU_RESETN,        // CPU RESET 버튼 (누르면 0): 전부 처음 상태로
    input  wire        BTNC,              // 가운데: 짧게 = 재생/정지, 길게 = 녹음 모드
    input  wire        BTNU,              // 위: 이전 트랙
    input  wire        BTND,              // 아래: 짧게 = 다음 트랙, 1초 = 스위치/피에조 모드 전환
    input  wire        BTNL,              // 왼쪽: BPM -5 (녹음 모드: 기준 크기 내리기)
    input  wire        BTNR,              // 오른쪽: BPM +5 (녹음 모드: 기준 크기 올리기)
    input  wire [15:0] SW,                // 스위치 16개: SW15 = 1번 칸 ... SW0 = 16번 칸
    output wire [15:0] LED,               // LED 16개: 악보 + 재생 위치 / 소리 크기 / 패드 진단
    output wire        CA,                // 7세그 세그먼트 a (0 = 켬)
    output wire        CB,                // 세그먼트 b
    output wire        CC,                // 세그먼트 c
    output wire        CD,                // 세그먼트 d
    output wire        CE,                // 세그먼트 e
    output wire        CF,                // 세그먼트 f
    output wire        CG,                // 세그먼트 g
    output wire        DP,                // 7세그 점 (0 = 켬)
    output wire [7:0]  AN,                // 7세그 자리 선택 (0 = 켬)
    output wire        AUD_PWM,           // 오디오 PWM (오픈드레인)
    output wire        AUD_SD,            // 오디오 앰프 켜기 (1)
    output wire        LED16_R,           // 소리가 크면 켜지는 빨간 LED
    output wire        LED17_R,           // 녹음 중
    output wire        LED17_G,           // 녹음 완료 (0.5초)
    output wire        LED17_B,           // 소리를 기다리는 중
    output wire        M_CLK,             // 마이크 클럭
    input  wire        M_DATA,            // 마이크 데이터 (1비트)
    output wire        M_LRSEL,           // 마이크 채널 선택 (0으로 고정)
    input  wire [3:0]  PAD,               // 피에조 패드 (LM393 출력, Pmod JA1~JA4)
    output wire [3:0]  VGA_R,             // VGA 빨강 4비트
    output wire [3:0]  VGA_G,             // VGA 초록 4비트
    output wire [3:0]  VGA_B,             // VGA 파랑 4비트
    output wire        VGA_HS,            // VGA 수평 동기
    output wire        VGA_VS             // VGA 수직 동기
);
    wire clk = CLK100MHZ;                 // 모든 회로가 쓰는 클럭 (하나뿐)

    // ---------- 리셋: 전원 투입 직후 255클럭 + CPU RESET 버튼(누르면 0) ----------
    reg [7:0] por_cnt;                    // 전원 투입 뒤 클럭 수 (255에서 멈춤)
    reg [1:0] rbtn;                       // RESET 버튼 2단 동기화
    reg       rst;                        // 동기 리셋 (1 = 리셋 중) -> 모든 하위 모듈
    initial begin
        por_cnt = 8'd0;
        rbtn    = 2'b00;
        rst     = 1'b1;
    end
    always @(posedge clk) begin
        if (por_cnt != 8'hFF) por_cnt <= por_cnt + 8'd1;
        rbtn <= {rbtn[0], ~CPU_RESETN};
        rst  <= (por_cnt != 8'hFF) | rbtn[1];
    end

    // ---------- 타이밍 ----------
    wire sample_en, ms_en;                 // 50kHz 샘플 펄스, 1kHz 펄스 (각 1클럭)
    tick_gen #(.SAMPLE_DIV(SAMPLE_DIV), .MS_DIV(MS_DIV)) u_tick (
        .clk(clk), .rst(rst), .sample_en(sample_en), .ms_en(ms_en)
    );

    // ---------- 입력·UI ----------
    wire [4:0] press;                      // {C 짧게, U, D, L, R} 1클럭 펄스
    wire       c_long;                     // BTNC 길게 (녹음)
    wire       d_long;                     // BTND 길게 (모드 전환)
    wire       any_down;                   // 버튼이 하나라도 눌려 있음
    btn_ctrl u_btn (
        .clk(clk), .rst(rst), .ms_en(ms_en),
        .btn_raw({BTNC, BTNU, BTND, BTNL, BTNR}),
        .press(press), .c_long(c_long), .d_long(d_long), .any_down(any_down)
    );

    wire [15:0] toggle;                    // bit i = (i+1)번 칸 스위치가 젖혀짐
    sw_edge u_sw (
        .clk(clk), .rst(rst), .ms_en(ms_en), .sw_raw(SW), .toggle(toggle)
    );

    wire       rec_busy;                   // 녹음 모드
    wire [2:0] sel_trk;                    // 0~3 합성음, 4~7 녹음 트랙
    wire [7:0] bpm;                        // 빠르기 60~200
    wire       playing;                    // 1 = 재생 중
    wire       pad_mode;                   // 0 = 스위치 모드, 1 = 피에조 모드
    ui_ctrl u_ui (
        .clk(clk), .rst(rst), .press(press), .d_long(d_long), .hold(rec_busy),
        .sel_trk(sel_trk), .bpm(bpm), .playing(playing), .pad_mode(pad_mode)
    );

    // ---------- 시퀀서 ----------
    wire [3:0]  step;                      // 지금 칸 0~15
    wire [15:0] row_bits;                  // 고른 트랙의 16칸 (LED 표시용)
    wire [7:0]  col_bits;                  // 지금 칸에서 켜진 트랙 8개 (시퀀서가 칠 트랙)
    wire        step_en;                   // 칸이 바뀌는 순간 (1클럭)
    wire        half;                      // 지금 칸의 뒤쪽 절반 (패드 기록 칸 맞추기)
    wire [7:0]  seq_trig;                  // 시퀀서의 '쳐라' 펄스
    wire [7:0]  pad_trig;                  // 패드의 '쳐라' 펄스
    wire [7:0]  trig = seq_trig | pad_trig;    // {r4, r3, r2, r1, OH, CH, SD, BD}
    wire [127:0] all_bits;                 // 8트랙 전체 악보 (VGA 화면용)
    wire [7:0]  pad_flash;                 // 패드로 친 트랙 화면 강조
    wire [3:0]  pad_raw_seen, pad_hit_seen;    // 패드 진단 (입력 신호, 타격 인정)
    wire        pad_any;                   // 패드 타격 (녹음에는 쓰지 않음: 큰 소리에 패드가 같이 떨려서 녹음을 막았음)
    // 스위치는 스위치 모드에서만 악보를 바꾼다.
    wire [15:0] edit = pad_mode ? 16'd0 : toggle;

    // 피에조 모드에서 재생 중에 패드를 치면 그 소리를 악보에도 기록한다 (다음 마디부터 반복).
    //   pad_trig는 피에조 모드(녹음 모드 아님)에서만 나오므로 여기서는 재생 중인지만 본다.
    //   칸의 앞쪽 절반에 치면 지금 칸, 뒤쪽 절반에 치면 다음 칸에 기록한다 (가까운 칸으로 맞춤).
    //   다음 칸에 기록할 때는 방금 소리를 냈으므로, 바로 다음 칸에서는 한 번 치지 않는다 (두 번 울림 방지).
    //   멈춰 있을 때 친 것은 소리만 나고 기록하지 않는다.
    wire [7:0]  pad_set  = playing ? pad_trig : 8'd0;            // 칸을 켤 트랙
    wire [3:0]  pad_step = half ? step + 4'd1 : step;            // 켤 칸 (가까운 칸)
    wire [7:0]  pad_skip = (playing && half) ? pad_trig : 8'd0;  // 다음 칸에서 건너뛸 트랙

    pattern_mem u_pat (
        .clk(clk), .rst(rst), .toggle(edit), .sel_trk(sel_trk),
        .set_trk(pad_set), .set_step(pad_step), .step(step),
        .row_bits(row_bits), .col_bits(col_bits), .all_bits(all_bits)
    );
    step_seq #(.STEP_T(STEP_T)) u_seq (
        .clk(clk), .rst(rst), .playing(playing), .bpm(bpm), .col_bits(col_bits),
        .skip_set(pad_skip), .step(step), .step_en(step_en), .half(half), .trig(seq_trig)
    );

    // ---------- 피에조 패드 4개: 피에조 모드에서만 소리 ----------
    //   합성음 트랙을 고르면 패드 1~4 = 킥, 스네어, 닫힌 하이햇, 열린 하이햇
    //   r1~r4를 고르면     패드 1~4 = r1, r2, r3, r4 (r1, r2 = 4초 루프 시작, r3, r4 = 소리 없음)
    pad_ctrl #(.MIN_HI(PAD_MIN_HI)) u_pad (
        .clk(clk), .rst(rst), .ms_en(ms_en), .pad_raw(PAD),
        .bank(sel_trk[2]), .enable(pad_mode & ~rec_busy),
        .pad_trig(pad_trig), .any_hit(pad_any), .flash(pad_flash),
        .raw_seen(pad_raw_seen), .hit_seen(pad_hit_seen)
    );

    // ---------- 마이크와 녹음 ----------
    wire signed [15:0] mic;                // 마이크 소리 (50kHz, 16비트)
    wire               mic_en;             // mic에 새 값 (1클럭)
    mic_pdm #(.PDM_DIV(PDM_DIV), .CIC_R(CIC_R), .CIC_SHIFT(CIC_SHIFT)) u_mic (
        .clk(clk), .rst(rst), .m_data(M_DATA), .m_clk(M_CLK), .m_lrsel(M_LRSEL),
        .mic(mic), .mic_en(mic_en)
    );

    wire        rec_start, rec_done, smp_erase;     // 녹음 시작, 녹음 끝, 지우기 (각 1클럭)
    wire [1:0]  rec_slot, erase_slot;               // 녹음할 트랙, 지울 트랙 (0~3 = r1~r4, 실제로는 r1, r2만)
    wire        rec_listen, rec_now, rec_ok;        // 소리 기다림, 녹음 중, 녹음 완료 표시 (LD17)
    wire [15:0] meter;                     // 마이크 소리 크기 막대
    rec_ctrl u_rec (
        .clk(clk), .rst(rst), .ms_en(ms_en), .mic(mic), .mic_en(mic_en),
        .c_tap(press[4]), .c_long(c_long), .any_down(any_down), .sw_evt(|toggle),
        .thr_dn(press[1]), .thr_up(press[0]), .sel_trk(sel_trk[1:0]), .rec_ok(sel_trk[2] & ~sel_trk[1]),
        .rec_done(rec_done),
        .rec_start(rec_start), .rec_slot(rec_slot), .erase(smp_erase), .erase_slot(erase_slot),
        .busy(rec_busy), .listening(rec_listen), .recording(rec_now), .done_flash(rec_ok),
        .meter(meter)
    );

    wire [3:0]         has_smp;            // 녹음 트랙 r1~r4에 소리가 있음 (r3, r4는 항상 0)
    wire signed [12:0] w_sp;               // 녹음한 소리의 합 (r1, r2 재생기 4개, 이미 50%)
    // 녹음은 r1, r2만 된다 (rec_ok = r1 또는 r2를 고름). r3, r4는 메모리를 r1, r2에 몰아줘서 쓰지 않는다.
    // 재생/정지가 바뀐 클럭 = r1, r2(4초 루프)를 멈추는 신호.
    //   재생을 누르면 1번 칸에서 루프가 새로 시작하고, 정지를 누르면 루프도 같이 멈춘다.
    reg  play_d;                           // playing을 1클럭 늦춘 값
    always @(posedge clk) play_d <= rst ? 1'b0 : playing;
    wire play_edge = play_d ^ playing;     // 재생 시작 또는 정지 (1클럭)
    sampler #(.LOOP_LEN(LOOP_LEN)) u_smp (
        .clk(clk), .rst(rst), .sample_en(sample_en), .mic(mic), .mic_en(mic_en),
        .rec_start(rec_start), .rec_slot(rec_slot), .rec_done(rec_done),
        .erase(smp_erase), .erase_slot(erase_slot),
        .trig(trig[7:4]), .loop_cut(play_edge), .has_smp(has_smp), .wav(w_sp)
    );

    // ---------- 합성 음원 ----------
    wire signed [11:0] noise;              // 잡음 (스네어, 하이햇이 같이 씀)
    wire signed [11:0] w_bd, w_sd, w_ch, w_oh;     // 악기별 소리
    noise_lfsr u_noise (.clk(clk), .rst(rst), .noise(noise));

    voice_drum u_bd (                      // 킥: 180Hz -> 55Hz로 떨어지는 사인파
        .clk(clk), .rst(rst), .sample_en(sample_en), .trig(trig[0]), .wav(w_bd)
    );
    voice_snare u_sd (                     // 스네어: 190Hz 톤 + 잡음
        .clk(clk), .rst(rst), .sample_en(sample_en), .trig(trig[1]),
        .noise(noise), .wav(w_sd)
    );
    voice_hat #(.ASHIFT(10)) u_ch (        // 닫힌 하이햇: 짧게
        .clk(clk), .rst(rst), .sample_en(sample_en), .trig(trig[2]), .choke(1'b0),
        .noise(noise), .wav(w_ch)
    );
    voice_hat #(.ASHIFT(12)) u_oh (        // 열린 하이햇: 길게, 닫힌 하이햇이 치면 끊김
        .clk(clk), .rst(rst), .sample_en(sample_en), .trig(trig[3]), .choke(trig[2]),
        .noise(noise), .wav(w_oh)
    );

    // ---------- 오디오 출력 ----------
    wire signed [11:0] mix;                // 모든 소리를 섞은 값
    wire               pwm;                // PWM 출력 (1비트)
    mixer u_mix (
        .clk(clk), .rst(rst), .bd(w_bd), .sd(w_sd), .ch(w_ch), .oh(w_oh), .sp(w_sp), .mix(mix)
    );
    pwm_dac u_pwm (.clk(clk), .rst(rst), .mix(mix), .pwm(pwm));

    assign AUD_PWM = pwm ? 1'bz : 1'b0;    // 오픈드레인: 1은 high-Z(보드 풀업), 0은 0
    assign AUD_SD  = 1'b1;                 // 오디오 앰프 켜기
    assign LED16_R = (mix > 12'sd300) || (mix < -12'sd300);   // 스피커 없이 소리 확인용

    // ---------- 표시 ----------
    wire [6:0] seg;                        // 세그먼트 {g,f,e,d,c,b,a}
    seg7_ctrl u_seg (
        .clk(clk), .rst(rst), .ms_en(ms_en), .sel_trk(sel_trk), .bpm(bpm),
        .rec_on(rec_busy), .has_sel(sel_trk[2] & has_smp[sel_trk[1:0]]), .pad_mode(pad_mode),
        .seg(seg), .dp(DP), .an(AN)
    );
    assign {CG, CF, CE, CD, CC, CB, CA} = seg;

    wire [15:0] led_seq;                   // 악보와 재생 위치
    led_view u_led (
        .clk(clk), .rst(rst), .row_bits(row_bits), .step(step), .playing(playing),
        .led(led_seq)
    );
    // 피에조 모드의 LED:
    //   SW0 내림 (기본) : 스위치 모드와 같음 = 고른 트랙의 16칸 + 재생 위치
    //   SW0 올림        : 패드 진단 표시 (왼쪽 LED15부터)
    //     LED15~12 = 패드 1~4 입력 신호 (핀이 1이 되면 0.1초 켜짐. 회로를 안 꽂은 핀은 계속 켜짐)
    //     LED11~8  = 패드 1~4 타격 인정 (0.1초 켜짐)
    //     LED3~0   = 재생 중인 박자 (1박 = LED3 ... 4박 = LED0)
    //   피에조 모드에서는 스위치가 악보를 바꾸지 않으므로 SW0을 보기 선택에 쓴다.
    reg  [1:0]  sw0_s;                     // SW0 2단 동기화
    always @(posedge clk) sw0_s <= {sw0_s[0], SW[0]};
    wire [3:0] beat = playing ? (4'b1000 >> step[3:2]) : 4'b0000;      // 4칸 = 1박
    wire [15:0] led_pad = {pad_raw_seen[0], pad_raw_seen[1], pad_raw_seen[2], pad_raw_seen[3],   // 패드 1이 LED15
                           pad_hit_seen[0], pad_hit_seen[1], pad_hit_seen[2], pad_hit_seen[3],
                           4'b0000, beat};
    assign LED = rec_busy ? meter :                      // 녹음 모드: 마이크 소리 크기 막대
                 (pad_mode && sw0_s[1]) ? led_pad :      // 피에조 모드 + SW0 올림: 패드 진단
                 led_seq;                                // 그 밖: 16칸 + 재생 위치

    // LD17 (RGB LED): 파랑 = 소리 기다림, 빨강 = 녹음 중, 초록 = 녹음 완료
    //   너무 밝지 않게 1/8 시간만 켠다
    reg [9:0] dim_cnt;                     // 0~1023 반복
    always @(posedge clk) begin
        if (rst) dim_cnt <= 10'd0;
        else     dim_cnt <= dim_cnt + 10'd1;
    end
    wire dim = (dim_cnt < 10'd128);        // 1024클럭 중 128클럭만 1 (= 1/8 밝기)
    assign LED17_B = rec_listen & dim;
    assign LED17_R = rec_now    & dim;
    assign LED17_G = rec_ok     & dim;

    // ---------- VGA 화면 (640×480): 8트랙 × 16칸 악보와 재생 위치 ----------
    wire       pix_en, video_on;           // 25MHz 픽셀 펄스, 보이는 영역
    wire [9:0] hcnt, vcnt;                 // 지금 그리는 점의 위치
    vga_sync u_vga (
        .clk(clk), .rst(rst), .pix_en(pix_en), .hcnt(hcnt), .vcnt(vcnt),
        .video_on(video_on), .vga_hs(VGA_HS), .vga_vs(VGA_VS)
    );
    grid_draw u_grid (
        .clk(clk), .rst(rst), .pix_en(pix_en), .hcnt(hcnt), .vcnt(vcnt), .video_on(video_on),
        .all_bits(all_bits), .step(step), .playing(playing), .sel_trk(sel_trk), .bpm(bpm),
        .rec_on(rec_busy), .has_smp(has_smp), .flash(pad_flash), .pad_mode(pad_mode),
        .vga_r(VGA_R), .vga_g(VGA_G), .vga_b(VGA_B)
    );
endmodule
