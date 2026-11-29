# =============================================================
# vga_to_png.py : tb_vga가 만든 vga_out.txt를 PNG 그림(640x480)으로 바꾼다.
# -------------------------------------------------------------
#   vga_out.txt 한 줄 = 점 하나 "색(RGB 16진수 3자리) HS VS".
#   VS가 0으로 떨어지는 순간만 보고 화면 시작점을 찾으므로, 그림이 바르게 나오면
#   색 출력과 동기 신호의 시점도 맞다는 뜻이다. 동기 신호 주기와 위치도 같이 출력한다.
#
#   사용법: python3 vga_to_png.py [vga_out.txt] [출력.png]
#   필요한 패키지: numpy, Pillow  (pip install numpy pillow)
# =============================================================
import sys

import numpy as np
from PIL import Image

src = sys.argv[1] if len(sys.argv) > 1 else "vga_out.txt"
dst = sys.argv[2] if len(sys.argv) > 2 else "vga_screen.png"

rgb, hs, vs = [], [], []
for line in open(src):
    c, h, v = line.split()
    rgb.append(int(c, 16))
    hs.append(int(h))
    vs.append(int(v))
rgb = np.array(rgb)
hs = np.array(hs)
vs = np.array(vs)

hf = np.nonzero((hs[1:] == 0) & (hs[:-1] == 1))[0] + 1   # HS가 0으로 떨어지는 점 번호
vf = np.nonzero((vs[1:] == 0) & (vs[:-1] == 1))[0] + 1   # VS가 0으로 떨어지는 점 번호
print("HS 주기(점):", sorted(set(np.diff(hf).tolist())), "  <- 800이어야 함")
print("VS 주기(점):", np.diff(vf).tolist(), "  <- 420000 (= 800 x 525)이어야 함")

# 보이는 첫 줄은 VS가 떨어진 뒤 35줄 (동기 2줄 + 뒤 여백 33줄)
start = vf[0] + 35 * 800
img = np.zeros((480, 640, 3), dtype=np.uint8)
blank_bad = 0
for y in range(480):
    line = rgb[start + y * 800: start + y * 800 + 800]
    vis = line[:640]
    blank_bad += int(np.count_nonzero(line[640:]))        # 가로 여백은 검정이어야 함
    img[y, :, 0] = ((vis >> 8) & 0xF) * 17                 # 4비트 색 -> 8비트 (0~15 -> 0~255)
    img[y, :, 1] = ((vis >> 4) & 0xF) * 17
    img[y, :, 2] = (vis & 0xF) * 17

in_frame = (hf > start) & (hf < start + 480 * 800)
hs_off = sorted(set(((hf[in_frame] - start) % 800).tolist()))
print("줄 안에서 HS가 떨어지는 위치:", hs_off, "  <- [656]이어야 함")
print("가로 여백에 검정이 아닌 점:", blank_bad, "  <- 0이어야 함")
print("세로 여백에 검정이 아닌 점:", int(np.count_nonzero(rgb[vf[0]:start])), "  <- 0이어야 함")

Image.fromarray(img).save(dst)
print("저장:", dst)
