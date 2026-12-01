# -*- coding: utf-8 -*-
"""
PowerProbe 日志分析器：把 sessions.jsonl 聚合成 A/B 对比 HTML 报告。

用法：
    python analyze_power.py <sessions.jsonl 路径或所在目录> [输出.html]

指标口径：
- 采样间隔 3 秒；cpu_ms 是该 3 秒窗口内抖音进程的 CPU 时间(ms)，
  已含抖音自身 + 所有注入 tweak，因此 A/B 差值即为插件贡献。
- 只统计前台(fg=1)样本，排除后台节流干扰。
- CPU 占用率按"单核等效"计算：总CPU时间 / 前台时长；多核场景可 >100%。
"""
import json, sys, os, datetime, html

SAMPLE_SEC = 3.0
VERSION_ORDER = ["baseline", "L1", "L2", "L3", "unknown"]


def load(path):
    if os.path.isdir(path):
        cands = [os.path.join(path, "sessions.jsonl")]
        cands += [os.path.join(r, f) for r, _, fs in os.walk(path) for f in fs if f.endswith(".jsonl")]
        path = next((c for c in cands if os.path.isfile(c)), None)
        if not path:
            raise SystemExit("未找到 sessions.jsonl")
    rows = []
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                rows.append(json.loads(line))
            except Exception:
                pass
    return path, rows


def sessions(rows):
    out = {}
    for r in rows:
        sid = r.get("session")
        if not sid:
            continue
        s = out.setdefault(sid, {"id": sid, "version": r.get("version", "unknown"),
                                 "samples": [], "starts": []})
        if r.get("event") == "start":
            s["starts"].append(r.get("ts"))
        if "cpu_ms" in r:
            s["samples"].append(r)
    return list(out.values())


def summarize(s):
    fg = [x for x in s["samples"] if x.get("fg") == 1]
    if not fg:
        return None
    cpu_ms = sum(float(x.get("cpu_ms", 0)) for x in fg)
    rss = [float(x.get("rss_mb", 0)) for x in fg for _ in (0,)] if False else [float(x.get("rss_mb", 0)) for x in fg]
    t0, t1 = fg[0]["ts"], fg[-1]["ts"]
    wall_s = (t1 - t0) / 1000.0 if t1 > t0 else len(fg) * SAMPLE_SEC
    cpu_s = cpu_ms / 1000.0
    util = (cpu_s / wall_s * 100.0) if wall_s > 0 else 0.0
    return {
        "id": s["id"], "version": s["version"], "n": len(fg),
        "wall_s": wall_s, "cpu_s": cpu_s, "util": util,
        "rss_avg": sum(rss) / len(rss) if rss else 0.0,
        "rss_peak": max(rss) if rss else 0.0,
        "ts": t0,
    }


def fmt_dur(sec):
    return f"{sec/60:.1f} 分钟" if sec >= 90 else f"{sec:.0f} 秒"


def esc(x):
    return html.escape(str(x))


def build_html(path, sums, out):
    by_ver = {}
    for s in sums:
        by_ver.setdefault(s["version"], []).append(s)

    agg = {}
    for v, items in by_ver.items():
        tot_cpu = sum(x["cpu_s"] for x in items)
        tot_wall = sum(x["wall_s"] for x in items)
        agg[v] = {
            "sessions": len(items),
            "cpu_s": tot_cpu, "wall_s": tot_wall,
            "util": (tot_cpu / tot_wall * 100.0) if tot_wall else 0.0,
            "rss_avg": sum(x["rss_avg"] for x in items) / len(items),
            "cpu_per_min": (tot_cpu / tot_wall * 60.0) if tot_wall else 0.0,
        }

    base_util = agg.get("baseline", {}).get("util")
    def saving(v):
        if not base_util or v not in agg:
            return None
        return (1 - agg[v]["util"] / base_util) * 100.0

    # 明细表
    detail_rows = ""
    for s in sorted(sums, key=lambda x: x["ts"]):
        detail_rows += (f"<tr><td class='mono'>{esc(s['id'])}</td>"
                        f"<td><span class='badge b-{esc(s['version'])}'>{esc(s['version'])}</span></td>"
                        f"<td>{fmt_dur(s['wall_s'])}</td><td>{s['n']}</td>"
                        f"<td>{s['cpu_s']:.1f}</td><td class='num'>{s['util']:.1f}%</td>"
                        f"<td>{s['rss_avg']:.0f} / {s['rss_peak']:.0f}</td></tr>")

    # 聚合表
    agg_rows = ""
    for v in VERSION_ORDER:
        if v not in agg:
            continue
        a = agg[v]
        sv = saving(v)
        sv_txt = "—" if sv is None else (f"<span class='{'good' if sv>=0 else 'bad'}'>{sv:+.1f}%</span>")
        agg_rows += (f"<tr><td><span class='badge b-{v}'>{v}</span></td>"
                     f"<td>{a['sessions']}</td><td>{a['cpu_per_min']:.1f}</td>"
                     f"<td class='num'>{a['util']:.1f}%</td>"
                     f"<td>{a['rss_avg']:.0f}</td><td>{sv_txt}</td></tr>")

    # 柱状图（纯 SVG）
    vals = [(v, agg[v]["util"]) for v in VERSION_ORDER if v in agg]
    maxv = max([x[1] for x in vals] + [1])
    bars = ""
    bar_w, gap, base_y, max_h = 110, 40, 240, 190
    x = 60
    colors = {"baseline": "#e5484d", "L1": "#f5a524", "L2": "#30a46c", "L3": "#0090ff", "unknown": "#8b8b8b"}
    for v, util in vals:
        h = util / maxv * max_h
        sv = saving(v)
        label = f"{sv:+.0f}%" if sv is not None else ""
        bars += (f"<rect x='{x}' y='{base_y-h:.1f}' width='{bar_w}' height='{h:.1f}' rx='6' fill='{colors.get(v,'#888')}'/>"
                 f"<text x='{x+bar_w/2}' y='{base_y-h-8:.1f}' text-anchor='middle' class='barnum'>{util:.1f}%</text>"
                 f"<text x='{x+bar_w/2}' y='{base_y-h-26:.1f}' text-anchor='middle' class='barsave'>{label}</text>"
                 f"<text x='{x+bar_w/2}' y='{base_y+22}' text-anchor='middle' class='barlabel'>{v}</text>")
        x += bar_w + gap
    chart_w = max(560, x + 20)

    now = datetime.datetime.now().strftime("%Y-%m-%d %H:%M")
    doc = f"""<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>PowerProbe 耗电对比报告</title>
<style>
:root{{--bg:#fafafa;--card:#fff;--ink:#1a1a1a;--sub:#666;--line:#e5e5e5;--accent:#0090ff}}
*{{box-sizing:border-box}}
body{{margin:0;background:var(--bg);color:var(--ink);font:14px/1.6 -apple-system,"PingFang SC","Microsoft YaHei",sans-serif}}
.wrap{{max-width:960px;margin:0 auto;padding:32px 20px 60px}}
h1{{font-size:26px;margin:0 0 6px}}
h2{{font-size:18px;margin:32px 0 12px;padding-left:10px;border-left:4px solid var(--accent)}}
.meta{{color:var(--sub);font-size:13px;margin-bottom:24px}}
.card{{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:18px 20px;margin-bottom:16px}}
table{{width:100%;border-collapse:collapse;font-size:13px}}
th,td{{padding:9px 10px;text-align:left;border-bottom:1px solid var(--line)}}
th{{background:#f5f5f5;color:var(--sub);font-weight:600}}
tr:last-child td{{border-bottom:none}}
td.num{{font-variant-numeric:tabular-nums;font-weight:600}}
.mono{{font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12px;color:var(--sub)}}
.badge{{display:inline-block;padding:2px 9px;border-radius:20px;font-size:12px;font-weight:600;color:#fff}}
.b-baseline{{background:#e5484d}}.b-L1{{background:#f5a524}}.b-L2{{background:#30a46c}}.b-L3{{background:#0090ff}}.b-unknown{{background:#888}}
.good{{color:#30a46c;font-weight:700}}.bad{{color:#e5484d;font-weight:700}}
.note{{background:#fff8e6;border:1px solid #ffe0a3;border-radius:10px;padding:14px 16px;color:#7a5b00;font-size:13px}}
.note b{{color:#5c4300}}
svg{{display:block;max-width:100%;height:auto}}
.barnum{{font-size:13px;font-weight:700;fill:#1a1a1a}}
.barsave{{font-size:12px;font-weight:600;fill:#30a46c}}
.barlabel{{font-size:13px;fill:#555;font-weight:600}}
.gloss{{color:var(--sub);font-size:12px;margin-top:8px}}
</style></head><body>
<div class="wrap">
<h1>PowerProbe 耗电对比报告</h1>
<div class="meta">生成时间 {now} · 数据源 {esc(os.path.basename(path))} · 采样间隔 {SAMPLE_SEC:.0f}s · 仅统计前台</div>

<div class="note"><b>指标口径：</b>CPU 占用率 = 抖音进程前台期间消耗的 CPU 时间 ÷ 前台时长（单核等效，多核可 &gt;100%）。
该值包含抖音自身 + 全部注入 tweak，因此 <b>A/B 差值即为省电补丁的实际贡献</b>。屏幕、网络、GPU 等功耗不在此指标内。</div>

<h2>版本聚合对比</h2>
<div class="card">
<table><thead><tr><th>版本</th><th>会话数</th><th>CPU 秒/分钟</th><th>CPU 占用率</th><th>平均内存 MB</th><th>相对基线节省</th></tr></thead>
<tbody>{agg_rows or "<tr><td colspan=6>无数据</td></tr>"}</tbody></table>
<div class="gloss">baseline = 原版抖音优化；L1 = 仅降轮询；L2 = +关玻璃；L3 = +切远程（最终省电版）</div>
</div>

<h2>CPU 占用率可视化</h2>
<div class="card">
<svg viewBox="0 0 {chart_w} 285" width="{chart_w}">
<line x1="40" y1="{240}" x2="{chart_w-20}" y2="{240}" stroke="#ccc"/>
{bars}
</svg>
</div>

<h2>各会话明细</h2>
<div class="card">
<table><thead><tr><th>会话 ID</th><th>版本</th><th>前台时长</th><th>样本</th><th>CPU 秒</th><th>CPU 占用率</th><th>内存 均值/峰值 MB</th></tr></thead>
<tbody>{detail_rows or "<tr><td colspan=7>无数据</td></tr>"}</tbody></table>
</div>

<div class="note"><b>测试建议：</b>每个版本在相同场景下（如同样刷 10 分钟推荐流）测 2–3 次取平均；
切换版本后务必杀掉抖音后台重开，让探针生成新 session。电量百分比变化慢，请以 CPU 占用率差值为准。</div>
</div></body></html>"""
    open(out, "w", encoding="utf-8").write(doc)
    return out, agg


def main():
    if len(sys.argv) < 2:
        raise SystemExit("用法: python analyze_power.py <sessions.jsonl 或目录> [输出.html]")
    src = sys.argv[1]
    out = sys.argv[2] if len(sys.argv) > 2 else "耗电对比报告.html"
    path, rows = load(src)
    sums = [x for x in map(summarize, sessions(rows)) if x]
    if not sums:
        raise SystemExit("未解析到有效的前台采样数据")
    out, agg = build_html(path, sums, out)
    print(f"会话数: {len(sums)}")
    for v in VERSION_ORDER:
        if v in agg:
            print(f"  {v:<9} 会话={agg[v]['sessions']} CPU占用率={agg[v]['util']:.1f}% CPU秒/分={agg[v]['cpu_per_min']:.1f}")
    print(f"报告: {out}")


if __name__ == "__main__":
    main()
