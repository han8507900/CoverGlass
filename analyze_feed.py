# -*- coding: utf-8 -*-
"""
FeedProbe 日志分析：判断「上滑刷不出新视频」卡在哪一环。

用法：
    python analyze_feed.py feed.jsonl

原理：
  日志里有四类事件：
    start   会话快照（装了哪些插件、抖音优化版本、低赞阈值）
    scroll  主 feed 滚动（y 位置、content_h 内容高度、remain 距底部、near 是否接近底部）
    reload  feed 数据刷新（items 可见 cell 数、content_h）
    insert  新数据插入（n 插入条数、content_h）
    tick    2 秒心跳（仅用于时间轴对齐）

  核心判据：
  1) 用户是否真的在翻页 —— scroll 事件的 y 是否持续增大、反复触发
  2) 是否滑到底 —— 是否出现 near=1 且 remain 长期不降
  3) 有没有新数据进来 —— reload/insert 之后 content_h 是否增长
  4) 若 near=1 且长时间无 insert、content_h 不涨 → 加载链路断了
     （结合快照配置，判断最可能是：低赞过滤吃空 / 双过滤冲突 / 手势被吞 / 预加载没触发）
"""
import json, sys, statistics
from collections import Counter

def load(path):
    rows=[]
    with open(path, encoding="utf-8", errors="replace") as f:
        for ln in f:
            ln=ln.strip()
            if not ln: continue
            try: rows.append(json.loads(ln))
            except Exception: pass
    return rows

def analyze(rows):
    if not rows:
        print("日志为空"); return
    starts=[r for r in rows if r.get("event")=="start"]
    snaps=[r.get("snap",{}) for r in starts]
    print("="*72)
    print(f"会话数: {len(starts)}   事件总数: {len(rows)}")
    ev=Counter(r.get("event") for r in rows)
    print("事件分布:", dict(ev))
    if snaps:
        s=snaps[-1]
        print("\n--- 最近一次会话快照 ---")
        print(f"  抖音优化: {'已加载' if s.get('hasSJJ') else '未加载'}  版本标记: {s.get('sjjVer')}")
        print(f"  DYYY: {'已加载' if s.get('hasDYYY') else '未加载'}   DySkin: {'已加载' if s.get('hasDySkin') else '未加载'}")
        print(f"  DYYYFilterLowLikes = {s.get('DYYYFilterLowLikes')}")
        print(f"  DYYYEnableAutoPlay = {s.get('DYYYEnableAutoPlay')}  DYYYisEnableAutoPlay = {s.get('DYYYisEnableAutoPlay')}")
        print(f"  sjj_recommend_filter = {s.get('sjj_recommend_filter')}  sjj_auto_play = {s.get('sjj_auto_play')}")
        print(f"  已加载 dylib: {', '.join(s.get('dylibs',[]))}")

    # 取最后一个 session 分析
    last_session = starts[-1].get("session") if starts else None
    rs=[r for r in rows if r.get("session")==last_session]
    scrolls=[r for r in rs if r.get("event")=="scroll"]
    reloads=[r for r in rs if r.get("event")=="reload"]
    inserts=[r for r in rs if r.get("event")=="insert"]

    print("\n--- 滚动/加载统计（最近会话）---")
    print(f"  scroll 事件: {len(scrolls)}  reload: {len(reloads)}  insert: {len(inserts)}")

    if not scrolls:
        print("\n[结论] 没有捕获到主 feed 的滚动事件。")
        print("  可能原因: (a) 探针没注入到抖音 / 没重装抖音; (b) feed 视图识别条件没命中")
        print("  建议: 确认 deb 已安装、ElleKit 生效、杀掉抖音重开后再刷。")
        return

    ys=[r.get("y",0) for r in scrolls]
    print(f"  contentOffset.y: 最小 {min(ys):.0f} → 最大 {max(ys):.0f}  (跨度 {max(ys)-min(ys):.0f})")
    print(f"  content_h 最大值: {max([r.get('content_h',0) for r in scrolls] + [r.get('content_h',0) for r in reloads] + [r.get('content_h',0) for r in inserts]):.0f}")

    near_count=sum(1 for r in scrolls if r.get("near")==1)
    print(f"  接近底部(near=1)的采样: {near_count}/{len(scrolls)}")

    # 时间线：把事件按 ts 排序，输出关键片段
    timeline=sorted([r for r in rs if r.get("event") in ("scroll","reload","insert")],
                    key=lambda x:x.get("ts",0))
    if not timeline: return
    t0=timeline[0].get("ts",0)
    print("\n--- 关键时间线（相对秒）---")
    shown=0
    prev_kind=None
    for r in timeline:
        kind=r["event"]
        # 折叠连续 scroll：只在 near 变化或首次/末次显示
        if kind=="scroll":
            near=r.get("near")
            if near==prev_kind and shown>40: continue
            prev_kind=near
        rel=(r.get("ts",0)-t0)/1000.0
        if kind=="scroll":
            print(f"  [{rel:7.1f}s] scroll  y={r.get('y',0):7.0f} remain={r.get('remain',0):7.0f} near={r.get('near')}")
        elif kind=="reload":
            print(f"  [{rel:7.1f}s] RELOAD  visible_items={r.get('items')} content_h={r.get('content_h',0):.0f}")
        elif kind=="insert":
            print(f"  [{rel:7.1f}s] INSERT  n={r.get('n')} content_h={r.get('content_h',0):.0f}")
        shown+=1
        if shown>90:
            print("  ... (后续省略)"); break

    # ---- 自动诊断 ----
    print("\n"+"="*72)
    print("诊断结论")
    print("="*72)
    max_content=max([r.get("content_h",0) for r in scrolls] + [r.get("content_h",0) for r in reloads] + [r.get("content_h",0) for r in inserts])
    content_ever_grew = False
    chs=[r.get("content_h",0) for r in sorted(timeline,key=lambda x:x.get("ts",0)) if r.get("content_h")]
    if len(chs)>=2 and max(chs)-chs[0] > 300:
        content_ever_grew=True

    findings=[]
    if near_count>0 and not content_ever_grew:
        findings.append("A. 用户滑到了接近底部，但 content_h 始终没有增长 → 新视频根本没加载进来")
    if near_count==0 and max(ys)-min(ys) < 500:
        findings.append("B. contentOffset.y 几乎不变 → 上滑手势可能没生效（被吞 / feed 卡死）")
    if not inserts:
        findings.append("C. 全程没有 insert 事件 → 抖音没有往 feed 追加新数据")

    s=snaps[-1] if snaps else {}
    lowlikes=str(s.get("DYYYFilterLowLikes",""))
    try:
        ll=int(lowlikes)
    except Exception:
        ll=0
    if ll>=5000:
        findings.append(f"D. DYYY 低赞阈值={ll}（偏高），且抖音优化推荐过滤={s.get('sjj_recommend_filter')} → 两套过滤叠加，可能把整批新视频过滤空")

    if not findings:
        findings.append("没有明显断流特征。可能是偶发网络/风控，或多插件偶发状态错乱。")

    for x in findings:
        print("  -",x)

    print("\n建议（按优先级）:")
    print("  1. 把 DYYY 低赞阈值临时降到 1000 刷一天：若不卡 → 就是阈值断流，调到你可接受的值")
    print("  2. 仍卡 → 关掉抖音优化的'推荐流过滤'，DYYY 过滤保留 10000")
    print("  3. 仍卡 → 关抖音优化'平滑滑动'+ DYYY'自动播放'，排除手势/播放状态冲突")
    print("  4. 仍卡 → 说明是 willDisplayCell 级代码冲突，DySkin 与 DYYY 需二选一")

if __name__=="__main__":
    path=sys.argv[1] if len(sys.argv)>1 else "feed.jsonl"
    analyze(load(path))
