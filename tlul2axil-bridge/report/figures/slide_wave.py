# Waveform figure for the final presentation (verification slide).
# Usage: python slide_wave.py wave.txt   (wave.txt = "grep '^W '" output of tb_wave.v)
import sys
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt

rows = [l.split()[1:] for l in open(sys.argv[1] if len(sys.argv) > 1 else "wave.txt")]
names = ["cyc","a_valid","a_ready","a_opcode","m_awvalid","m_awready","m_wvalid","m_wready","m_bvalid","m_bready",
         "m_arvalid","m_arready","m_rvalid","m_rready","d_valid","d_ready","d_error","d_opcode","d_data","dfire","state"]
cols = {n: [r[i] for r in rows] for i, n in enumerate(names)}
cyc = [int(c) for c in cols["cyc"]]; N = len(cyc)

show = ["a_valid","a_ready","m_awvalid","m_awready","m_wvalid","m_wready","m_bvalid","m_bready",
        "m_arvalid","m_arready","m_rvalid","m_rready","d_valid","d_ready","d_data","state"]
bus = {"d_data", "state"}
stname = {"0":"IDLE","1":"RD","2":"WR","3":"RESP"}
INK, FILL, HI = "#1f4e79", "#eef3f8", "#c0392b"

fig, ax = plt.subplots(figsize=(8.6, 5.0))
H = 0.58
def ypos(n): return -show.index(n)

# highlighted regions: (first cycle, last cycle, top signal, bottom signal, badge)
regions = [(5, 6, "m_awvalid", "m_wready", "1"),
           (10, 11, "m_bvalid", "d_valid", "2"),
           (18, 20, "d_valid", "d_data", "3")]
for c0, c1, top, bot, tag in regions:
    i0, i1 = cyc.index(c0), cyc.index(c1) + 1
    y0, y1 = ypos(bot) - 0.15, ypos(top) + H + 0.15
    ax.add_patch(plt.Rectangle((i0, y0), i1 - i0, y1 - y0, fc="#fdecea", ec=HI, lw=1.0, zorder=0))
    ax.text(i0, y1, tag, ha="center", va="center", fontsize=8, color="white", weight="bold", zorder=6,
            bbox=dict(boxstyle="circle,pad=0.25", fc=HI, ec="none"))

for n in show:
    y = ypos(n); v = cols[n]
    if n not in bus:
        xs, ys = [], []
        for i in range(N):
            lv = int(v[i]); xs += [i, i + 1]; ys += [y + lv * H] * 2
        ax.plot(xs, ys, color=INK, lw=1.3, zorder=3)
    else:
        i = 0
        while i < N:
            j = i
            while j + 1 < N and v[j + 1] == v[i]: j += 1
            lab = stname[v[i]] if n == "state" else ("0" if v[i] == "00000000" else v[i].upper())
            ax.add_patch(plt.Polygon([(i+.12,y),(i,y+H/2),(i+.12,y+H),(j+.88,y+H),(j+1,y+H/2),(j+.88,y)],
                         closed=True, fc=FILL, ec=INK, lw=1.0, zorder=3))
            ax.text((i + j + 1) / 2, y + H / 2, lab, ha="center", va="center", fontsize=7.5, zorder=4)
            i = j + 1
    ax.text(-0.3, y + H / 2, n, ha="right", va="center", fontsize=8.5, family="monospace")

for i in range(N + 1): ax.axvline(i, color="#e3e3e3", lw=0.5, zorder=0)
for i in range(N): ax.text(i + 0.5, 0.95, str(cyc[i]), ha="center", fontsize=7, color="#777")
ax.text(-0.3, 0.95, "cycle", ha="right", fontsize=7.5, color="#777")

# transaction labels on top
def phase(c0, c1, txt):
    i0, i1 = cyc.index(c0), cyc.index(c1) + 1
    ax.annotate("", xy=(i0, 1.55), xytext=(i1, 1.55), arrowprops=dict(arrowstyle="<->", color="#555", lw=0.8))
    ax.text((i0 + i1) / 2, 1.75, txt, ha="center", fontsize=8, color="#333")
phase(4, 11, "PutFullData  0x40 ← 0x1234ABCD")
phase(12, 20, "Get  0x40  → 0x1234ABCD")

ax.set_xlim(-2.9, N + 0.1); ax.set_ylim(-len(show) + 0.2, 2.1); ax.axis("off")
plt.tight_layout(pad=0.2)
plt.savefig("slide_wave.png", dpi=250)
