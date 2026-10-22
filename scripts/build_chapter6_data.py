#!/usr/bin/env python3
"""Build comment-data-ch6.json for 诳言法师的十三试炼_无光之神是为妖
(chapter 35266206004432709 / ccid 98938259748479782，站点第224章，作者口径第75章).

与 ch2~ch5 同一数据口径：58 列合体 CSV（起点后台导出 49 列 +
作者视角打标 9 列，v4 口径全量逐条打标），标签直接行内取。

本章数据情况（实测，与 ch3/ch4/ch5 均有差异）：
- 源 txt：Desktop/评论/章节原文/98938259748479782_第224章_无光之神是为妖.md，
  首行为 `# 《书名》第224章 …（万字）` 标题行，其后正文 200 行（空行分隔）。
- segmentId 为本章级编号（1~220，与 ugc_level3_id 100% 一致）；sid=-1（27 行，
  quote=章节标题）与 sid=0（17 行，无 quote，章末"本章说"）→ 章评，共 44；
  sid=-10（3 行）/-110（1 行）= 混入的其他章评论 → 未匹配模块。
- **坑 1：md 是修订文本，与站点原文有个别单字差**——quote（站点原文）
  "神也会迎来陌路"，md 已是"末路"（读者捉虫后的修正）；"我有过传修的经验"
  vs md"转修的经验"。因此**不做 quote 引导反向修正**（会把 md 改回错字），
  锚定用模糊前缀容错（ratio>=0.92 且 quote 归一长度>=12），正文以 md 为权威。
- **坑 2：md 比站点少结尾约 20 段**——md 止于"然而在那末路的彼端，仍有极
  数者向她祈祷。"（约站点 sid 200），sid 201~220 的结尾段（含 sid 220
  "原来你一直在我身旁。"97 条评论）在 md 完全缺失，以 quote 为权威文本
  按 sid 顺序注入到章末。无 quote 的 sid（200/204/209~211/214/216/217）
  无法恢复，属数据边界。
- **坑 3：quote 有繁体**（读者端繁体显示），opencc t2s 归一后匹配。
- 匹配策略：sid 升序游标前缀锚定 + 模糊前缀容错 + 章末缺失注入；
  本章站点分段与 md 行 1:1（118 锚定 / 0 行内切分 / 0 跨行），
  无 ch5 的行内切分与广告剔除需求。
"""

from __future__ import annotations

import argparse
import csv
import difflib
import json
import re
from collections import Counter
from copy import deepcopy
from pathlib import Path

from opencc import OpenCC

DEFAULT_CSV = Path(
    "/Users/moomin/WorkBuddy/评论skill/outputs/35266206004432709-诳言法师的十三试炼/tagged_comments.csv"
)
DEFAULT_OUT = Path("comment-data-ch6.json")
CHAPTER_TXT = Path(
    "/Users/moomin/Desktop/评论/章节原文/98938259748479782_第224章_无光之神是为妖.md"
)

T2S = OpenCC("t2s")

FIXED_ORDER = [
    ("好评", "👍"), ("差评", "🍅"), ("建议", "💡"), ("疑问", "❓"),
    ("提及作者", "👈"),
    ("明确提及其他书籍/作者/其他领域的作品如游戏影视", "📚"),
    ("剧透", "🎬"), ("捉虫", "🐛"), ("精彩二创", "🍚"),
    ("建议加精的精彩评论", "⭐"), ("建议屏蔽或禁言的评论", "🚫"),
    ("金句/名场面/高光", "✨"),
]
FIXED_NAMES = {name for name, _ in FIXED_ORDER}

# 模糊前缀容错阈值（md 修订版 vs 站点 quote 的单字差）
FUZZY_MIN = 0.92
FUZZY_MIN_LEN = 12


def norm_text(value: str) -> str:
    """归一化：只保留汉字/字母/数字（去全部标点与空白）。"""
    return re.sub(r"[^\w\u4e00-\u9fff]+", "", re.sub(r"\s+", "", value or ""))


def load_raw_lines() -> list[str]:
    text = CHAPTER_TXT.read_text(encoding="utf-8")
    lines = [ln.strip() for ln in text.split("\n")]
    # 跳过 `# 《…》第N章 …` 标题行与空行
    return [ln for ln in lines if ln and not ln.startswith("# ")]


def parse_content(value: str) -> str:
    try:
        arr = json.loads(value)
        if isinstance(arr, list) and arr:
            return str(arr[0].get("context") or "").replace("\\n", "\n").strip()
    except json.JSONDecodeError:
        pass
    return value.strip()


def split_tags(value) -> list[str]:
    if isinstance(value, list):
        parts = value
    else:
        parts = str(value or "").replace("；", ";").split(";")
    tags: list[str] = []
    for tag in parts:
        tag = str(tag).strip()
        if tag and tag not in tags:
            tags.append(tag)
    return tags


def get_sid(row) -> int | None:
    try:
        return json.loads(row["extend1"]).get("segmentId")
    except (json.JSONDecodeError, KeyError):
        return None


def get_ip(row) -> str:
    try:
        return str(json.loads(row["extend2"]).get("ipLoc") or "").strip()
    except (json.JSONDecodeError, KeyError):
        return ""


def check_monotonic(sid_to_pos: dict[int, int], stage: str) -> None:
    items = sorted(sid_to_pos.items())
    for k in range(len(items) - 1):
        if items[k][1] > items[k + 1][1]:
            raise SystemExit(f"{stage} 匹配非单调: sid{items[k]} -> sid{items[k+1]}")


def build_paragraphs(rows: list[dict]):
    """确定性锚定构建分段（ch6 专用）：

    1) sid 升序 + 游标前缀锚定：quote（t2s 归一）是某行前缀 → 锚定该行；
       精确失败时模糊前缀容错（行前 len(nq) 字符 vs quote，ratio>=0.92），
       用于 md 修订文本与站点原文的单字差（陌路/末路、传修/转修）。
    2) 完全缺失的 sid：以 quote 原文为段落文本，插入到"更大的已锚定 sid
       的段落"之前；无更大锚定 sid → 追加到末尾（本章 13 个缺失 sid 全在章末）。
    3) 不做 quote 引导错字修正（md 是修订版，quote 反而是站点错字版）。
    """
    raw_lines = load_raw_lines()
    line_norm = [norm_text(p) for p in raw_lines]

    sid_quotes: dict[int, str] = {}
    for row in rows:
        sid = get_sid(row)
        if sid is not None and sid > 0:
            q = (row["quote_msg"] or "").strip()
            if q and (sid not in sid_quotes or len(q) > len(sid_quotes[sid])):
                sid_quotes[sid] = q
    sid_nq = {sid: norm_text(T2S.convert(q)) for sid, q in sid_quotes.items()}
    sid_nq = {sid: nq for sid, nq in sid_nq.items() if nq}

    # ---- 阶段 1：游标前缀锚定（精确 + 模糊容错） ----
    L = len(raw_lines)
    anchors: dict[int, int] = {}  # sid -> 行号
    fuzzy_hits: list[tuple[int, int]] = []
    missing: list[int] = []
    cursor = 0
    for sid in sorted(sid_nq):
        nq = sid_nq[sid]
        hit = None
        exact = False
        for n in range(cursor, L):
            if line_norm[n].startswith(nq):
                hit, exact = n, True
                break
            seg = line_norm[n][: len(nq)]
            if len(nq) >= FUZZY_MIN_LEN and len(seg) == len(nq):
                if difflib.SequenceMatcher(None, nq, seg, autojunk=False).ratio() >= FUZZY_MIN:
                    hit = n
                    break
        if hit is None:
            missing.append(sid)
        else:
            anchors[sid] = hit
            if not exact:
                fuzzy_hits.append((sid, hit))
            cursor = hit
    check_monotonic(anchors, "前缀锚定")

    # ---- 阶段 2：段落组装（行即段落，1:1） ----
    paragraphs: list[str] = list(raw_lines)
    sid_to_idx: dict[int, int] = dict(anchors)

    # ---- 阶段 3：缺失注入（quote 为权威，插到更大锚定 sid 段落之前 / 章末追加） ----
    injected_info: list[tuple[int, int, str]] = []
    for sid in missing:  # missing 已升序
        greater = [idx for s2, idx in sid_to_idx.items() if s2 > sid]
        insert_at = min(greater) if greater else len(paragraphs)
        text = sid_quotes[sid]
        paragraphs.insert(insert_at, text)
        for s2 in list(sid_to_idx):
            if sid_to_idx[s2] >= insert_at:
                sid_to_idx[s2] += 1
        sid_to_idx[sid] = insert_at
        injected_info.append((sid, insert_at, text))
    check_monotonic(sid_to_idx, "注入")

    unmatched_sids = sorted(s for s in sid_nq if s not in sid_to_idx)
    return paragraphs, sid_to_idx, fuzzy_hits, injected_info, unmatched_sids


def build_payload(csv_path: Path) -> dict:
    rows = list(csv.DictReader(open(csv_path, encoding="utf-8-sig")))
    paras, sid_to_idx, fuzzy_hits, injected, unmatched_sids = build_paragraphs(rows)

    print(f"段落构建: {len(paras)} 段（md 200 行 + 注入 {len(injected)} 段），"
          f"锚定 {len(sid_to_idx) - len(injected)} sid")
    for sid, n in fuzzy_hits:
        print(f"  模糊锚定: sid{sid} @行{n}（md 修订版 vs 站点 quote 单字差，正文以 md 为权威）")
    for sid, at, text in injected:
        print(f"  注入缺失段: sid{sid} @段{at}: {text[:40]}")
    print(f"未匹配 sid: {unmatched_sids}")

    def target_of(row) -> int:
        sid = get_sid(row)
        # 章评两入口：sid=-1（标题节点）与 sid=0（章末"本章说"）——与 ch1-ch5 同口径
        if sid in (-1, 0):
            return -1
        if sid is not None and sid > 0:
            return sid_to_idx.get(sid, -(10000 + sid))
        if sid is None:
            return -9999
        return -(10000 + sid)  # 混入的其他章评论

    by_id: dict[str, dict] = {}
    mains: list[dict] = []
    reply_rows: list[tuple[dict, int]] = []
    fixed_counts: Counter[str] = Counter()
    content_counts: Counter[str] = Counter()
    tag_hit = 0

    for idx, row in enumerate(rows):
        body = parse_content(row.get("content") or row.get("safe_content") or "")
        if not body:
            continue
        guid = str(row["guid"] or "").strip()
        fixed = split_tags(row.get("作者视角_固定标签"))
        content = split_tags(row.get("作者视角_内容标签"))
        # v4 打标口径：固定标签名出现在内容标签列时提升合并进 fixedTags
        fixed_set = set(fixed)
        for t in content:
            if t in FIXED_NAMES and t not in fixed_set:
                fixed.append(t)
                fixed_set.add(t)
        content = [t for t in content if t not in FIXED_NAMES]
        if fixed or content:
            tag_hit += 1
        _tid = target_of(row)
        _quote = (row["quote_msg"] or "").strip()
        comment = {
            "id": str(row["ugc_id"]).strip(),
            "targetId": _tid,
            "targetType": "chapter",
            "targetText": (re.sub(r"\s+", " ", _quote)[:40] if _tid < -1 else ""),
            "parentId": "0",
            "topCommentId": "",
            "level": "main",
            "userGuid": guid,
            "nickname": guid or "匿名书友",
            "avatarUrl": "",
            "userBadge": "",
            "body": body,
            "fixedTags": fixed,
            "contentTags": content,
            "ipLocation": get_ip(row),
            "likeCount": int(row["like_count"] or 0),
            "createdAt": str(row["create_time"] or "").strip(),
            "sortValue": -1,
            "rowIndex": idx,
            "replies": [],
        }
        if row["parent_reply_id"] not in ("", "0"):
            comment["parentId"] = row["parent_reply_id"].strip()
            comment["topCommentId"] = row["top_reply_id"].strip()
            reply_rows.append((comment, idx))
        else:
            mains.append(comment)
            by_id[comment["id"]] = comment

    orphans = 0
    for reply, _ in reply_rows:
        parent = by_id.get(reply["topCommentId"]) or by_id.get(reply["parentId"])
        if not parent:
            orphans += 1
            continue
        reply["level"] = "reply"
        parent["replies"].append(reply)

    for comment in mains:
        fixed_counts.update(comment["fixedTags"])
        content_counts.update(comment["contentTags"])

    tags_out = [{"name": "全部", "count": len(mains), "kind": "all", "emoji": ""}]
    for name, emoji in FIXED_ORDER:
        if fixed_counts[name]:
            tags_out.append({"name": name, "count": fixed_counts[name], "kind": "fixed", "emoji": emoji})
    for tag, count in content_counts.most_common():
        tags_out.append({"name": tag, "count": count, "kind": "content", "emoji": ""})

    target_counts: Counter[str] = Counter()
    for comment in mains:
        target_counts[str(comment["targetId"])] += 1 + len(comment["replies"])

    chapter_total = target_counts.get("-1", 0)
    paragraph_total = sum(c for t, c in target_counts.items() if t != "-1")
    return {
        "source": {
            "fileName": csv_path.name,
            "rowCount": len(rows),
            "mainCount": len(mains),
            "replyCount": sum(len(c["replies"]) for c in mains),
            "orphanReplyCount": orphans,
            "chapterTotalCount": chapter_total,
            "paragraphTotalCount": paragraph_total,
            "paragraphTargetCount": len({t for t in target_counts if t != "-1"}),
            "tagMatchedCount": tag_hit,
        },
        "paragraphs": paras,
        "targetTotalCounts": dict(sorted(target_counts.items(), key=lambda kv: int(kv[0]))),
        "tagCounts": tags_out,
        "comments": mains,
    }


def compact_payload(payload: dict) -> dict:
    data = deepcopy(payload)
    data.pop("paragraphs", None)  # 段落嵌 index.html，不入评论 JSON

    def compact_comment(comment: dict) -> None:
        for key in (
            "id", "targetType", "parentId", "topCommentId",
            "level", "nickname", "avatarUrl", "userBadge",
        ):
            comment.pop(key, None)
        if comment.get("sortValue") == -1:
            comment.pop("sortValue", None)
        if comment.get("likeCount") == 0:
            comment.pop("likeCount", None)
        if not comment.get("fixedTags"):
            comment.pop("fixedTags", None)
        if not comment.get("contentTags"):
            comment.pop("contentTags", None)
        if not comment.get("ipLocation"):
            comment.pop("ipLocation", None)
        for reply in comment.get("replies") or []:
            compact_comment(reply)
        if not comment.get("replies"):
            comment.pop("replies", None)

    for comment in data["comments"]:
        compact_comment(comment)
    return data


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--csv", type=Path, default=DEFAULT_CSV)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT)
    parser.add_argument("--print-json", action="store_true")
    parser.add_argument("--dump-paragraphs", type=Path,
                        help="把最终分段写成 JSON（供嵌入 index.html）")
    args = parser.parse_args()

    payload = build_payload(args.csv)
    if args.dump_paragraphs:
        args.dump_paragraphs.write_text(
            json.dumps(payload["paragraphs"], ensure_ascii=False, indent=0),
            encoding="utf-8",
        )
    text = json.dumps(compact_payload(payload), ensure_ascii=False, separators=(",", ":"))
    text = text.replace("</", "<\\/")
    if args.print_json:
        print(text)
    else:
        args.out.write_text(text, encoding="utf-8")
    stats = payload["source"]
    print(
        "built chapter6 comment data: "
        f"{stats['mainCount']} main, {stats['replyCount']} replies, "
        f"{stats['paragraphTargetCount']} paragraph targets, "
        f"{stats['chapterTotalCount']} chapter comments, "
        f"{stats['orphanReplyCount']} orphans, tag-matched {stats['tagMatchedCount']}"
    )


if __name__ == "__main__":
    main()
