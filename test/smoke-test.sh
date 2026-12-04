#!/usr/bin/env bash
# 章节评论页冒烟测试 v2 —— 按 PRD §16 验收标准重写
#
# 用法： ./test/smoke-test.sh
# 依赖： agent-browser（/opt/homebrew/bin/agent-browser）、python3
#
# 三段断言：
#   A. 数据预处理 —— CSV → COMMENT_DATA 统计校验（不依赖浏览器）
#   B. 页面渲染 —— PRD §16 十二条验收的浏览器断言 + 评论名词知识卡片（comment-glossary/v1）
#   C. glossary 静默降级 —— comment-glossary.json 404 时评论照常渲染、无名词
#
# ⚠️ 断言锚点是当前 CSV 数据快照（4465 一级 / 3028 回复 / 172 有评段 /
#    章评 621 / 段评 6209）。CSV 更新后需同步改锚点并重新生成数据块。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PORT=${PORT:-8211}
URL="http://127.0.0.1:${PORT}/index.html"
BROWSER=${BROWSER:-agent-browser}

# ---------- A. 数据预处理校验 ----------
CSV_PATH="/Users/moomin/Documents/ChatGPT/New project/outputs/who_made_him_cultivate_ch1_comments/谁让他修仙的第1章评论_作者视角打标.csv"
if [ ! -f "$CSV_PATH" ]; then
  echo "SKIP: CSV 不存在，跳过数据段校验（$CSV_PATH）"
else
  BUILD_OUT=$(python3 "$DIR/scripts/build_comment_data.py" 2>/dev/null | tail -1)
  echo "build: $BUILD_OUT"
  echo "$BUILD_OUT" | grep -q "4465 main, 2365 replies, 171 paragraph targets, 663 orphan replies" \
    || { echo "FAIL: 数据预处理统计不符"; exit 1; }
  # 生成的数据块必须已在 index.html / comment-data.json 里（比较生成区与落盘区一致）
  python3 - "$DIR/scripts/build_comment_data.py" "$DIR/index.html" "$DIR/comment-data.json" <<'PYEOF'
import json, re, subprocess, sys, pathlib
script = pathlib.Path(sys.argv[1]); index = pathlib.Path(sys.argv[2]); data_json = pathlib.Path(sys.argv[3])
out = subprocess.run(["python3", str(script)], capture_output=True, text=True).stdout
block = re.search(r"// GENERATED_COMMENT_DATA_START.*?// GENERATED_COMMENT_DATA_END", out, re.S)
cur = re.search(r"// GENERATED_COMMENT_DATA_START.*?// GENERATED_COMMENT_DATA_END",
                index.read_text(encoding="utf-8"), re.S)
if not block or not cur:
    sys.exit("FAIL: 找不到生成数据块")
if block.group(0) != cur.group(0):
    sys.exit("FAIL: index.html 轻量元数据块与 CSV 最新构建不一致，请跑 build_comment_data.py --update-all")
expected_json = subprocess.run(
    ["python3", str(script), "--print-json"],
    capture_output=True, text=True, check=True
).stdout.splitlines()[0]
if json.loads(expected_json) != json.loads(data_json.read_text(encoding="utf-8")):
    sys.exit("FAIL: comment-data.json 与 CSV 最新构建不一致，请跑 build_comment_data.py --update-all")
PYEOF
  [ $? -eq 0 ] || exit 1
fi

# ---------- 起静态服务器 ----------
python3 -m http.server "$PORT" --directory "$DIR" >/dev/null 2>&1 &
SERVER_PID=$!
trap 'kill $SERVER_PID 2>/dev/null; wait $SERVER_PID 2>/dev/null; $BROWSER close >/dev/null 2>&1' EXIT
sleep 1.5

if ! curl -s -o /dev/null -w '%{http_code}' "$URL" | grep -q 200; then
  echo "FAIL: server did not start ($URL)"; exit 1
fi

# ---------- 打开页面 ----------
$BROWSER open "$URL" >/dev/null 2>&1
sleep 4

# ---------- B. 页面渲染断言 ----------
# JS 里用 key 断言，输出 "状态|名称|实际|期望"
JS=$(cat <<'JSEOF'
(async function(){
  var out = [];
  function chk(name, actual, expected){
    out.push((String(actual)===String(expected)?'PASS':'FAIL')+'|'+name+'|'+actual+'|'+expected);
  }
  var $  = function(s){ return document.querySelector(s); };
  var $$ = function(s){ return Array.prototype.slice.call(document.querySelectorAll(s)); };
  var wait = function(ms){ return new Promise(function(r){ setTimeout(r, ms); }); };

  // --- §16-1 默认展开评论侧边栏 + 全部评论视图 ---
  chk('抽屉默认展开', $('#cmDrawer').classList.contains('open'), true);
  chk('默认全部评论视图', !$('#cmDrawer').classList.contains('parasec'), true);
  chk('有效评论总数(732+6098)', $('#cmCount').textContent, '6830条');
  // 目录瘦身（2026-10-13）：《没钱修什么仙》只保留已接入数据的第1章，其余 15 章移除
  chk('目录仅6个可切换章节', $$('.lp-item[data-cid]').length, 6);
  chk('目录无未接入的占位章节', $$('#chapterList .lp-item').some(function(el){ return el.textContent.indexOf('第2章') >= 0; }), false);

  // --- 字体：LXGW WenKai GB 本地子集（fonts/lxgw-wenkai-gb-500.woff2，font-display:block 零闪烁）---
  chk('WenKai字体已预载', !!document.querySelector('link[href*="lxgw-wenkai-gb"]'), true);
  chk('无CDN字体依赖', !document.querySelector('link[href*="cdn.jsdelivr.net"]'), true);
  chk('标题字体族为WenKaiGB', getComputedStyle($('.chap-title')).fontFamily.indexOf('LXGW WenKai GB') >= 0, true);
  chk('标题字重500', getComputedStyle($('.chap-title')).fontWeight, '500');
  chk('正文字体族为WenKaiGB', getComputedStyle($('.para')).fontFamily.indexOf('LXGW WenKai GB') >= 0, true);
  chk('正文字重500', getComputedStyle($('.para')).fontWeight, '500');
  try {
    await document.fonts.load('500 20px "LXGW WenKai GB"', '修仙者说');
    chk('WenKai字体真实加载', document.fonts.check('500 20px "LXGW WenKai GB"', '修'), true);
  } catch(err) {
    chk('WenKai字体真实加载', 'load-error:' + err, true);
  }

  // --- §16-2 气泡：真实计数 / 0 不显示 / 标题胶囊 ---
  chk('段落数', $$('.para').length, 190);
  chk('有评段气泡数', $$('.para-bubble').length, 170);
  chk('标题章评胶囊显示', getComputedStyle($('#chapBubble')).display, 'flex');
  chk('标题章评数', $('#chapBubble').textContent, '732');
  chk('标题气泡复用热度样式', $('#chapBubble').classList.contains('lv-red'), true);
  chk('标题气泡与段泡同高', getComputedStyle($('#chapBubble')).height, getComputedStyle($('.para-bubble')).height);
  chk('标题气泡使用描边', getComputedStyle($('#chapBubble')).borderTopWidth, '1px');
  chk('段评总数', $('#chapSecTotal').textContent, '6098');
  chk('章评聚合计数(气泡最后一块)', $$('.cm-reference[data-target-id="-1"] .cm-ref-bubble')[0].textContent, '732');

  // --- §16-4 全部评论：AI 卡置顶 + 章节标题评论在首段之前 + 未匹配兜底 ---
  chk('AI总结卡存在', $$('.cm-ai-card').length, 1);
  chk('AI总结卡是首项', $('#cmList > :first-child').classList.contains('cm-ai-card'), true);
  // AI 卡默认收起 3 行（Figma 88-9492）；点击【展开全部】展开且按钮消失（Figma 97-14607）
  chk('AI卡默认收起', !!$('.cm-ai-body.clamped'), true);
  chk('AI卡收起高度60', getComputedStyle($('.cm-ai-body')).maxHeight, '60px');
  chk('AI卡有展开按钮', !!$('.cm-ai-expand'), true);
  // 展开全部按钮样式规格（doc/技术方案 §5.5.1：12px / 500 / rgba(20,30,41,0.64)）
  var expandCs = getComputedStyle($('.cm-ai-expand'));
  chk('展开按钮颜色', expandCs.color, 'rgba(20, 30, 41, 0.64)');
  chk('展开按钮字号12', expandCs.fontSize, '12px');
  chk('展开按钮字重500', expandCs.fontWeight, '500');
  $('.cm-ai-expand').click();
  chk('AI卡展开后无裁切', !!$('.cm-ai-body.clamped'), false);
  // 展开后底部显示【收起全文】按钮（用户补充：与展开按钮同样式）
  chk('AI卡展开后有按钮', !!$('.cm-ai-expand'), true);
  chk('AI卡展开后按钮为收起', $('.cm-ai-expand').textContent.trim().indexOf('收起') >= 0, true);
  chk('AI卡展开按钮文案精确', $('.cm-ai-expand').textContent.trim().indexOf('收起全文') < 0, true);
  chk('AI卡展开高度超3行', $('.cm-ai-body').getBoundingClientRect().height > 60, true);
  // 点击收起按钮可恢复 + 列表回到顶部（AI 卡是首项，回顶即可看到）
  $('.cm-list').scrollTop = 50;
  $('.cm-ai-expand').click();
  chk('AI卡收起后按钮为展开', $('.cm-ai-expand').textContent.trim().indexOf('展开') >= 0, true);
  chk('AI卡收起后列表回顶', $('.cm-list').scrollTop, 0);
  chk('聚合块总数(170段+1章评+1未匹配)', $$('.cm-full-module').length, 172);
  var modules = $$('.cm-full-module');
  chk('章节标题评论存在', !!$('.cm-full-module[data-target-id="-1"]'), true);
  chk('章节标题评论在首段之前', modules[0].getAttribute('data-target-id'), '-1');
  chk('首段评论块紧随章评', modules[1].getAttribute('data-target-id'), '0');
  chk('未匹配块数(CSV越界段191)', $$('.cm-unmatched-module').length, 1);
  chk('未匹配块排在最后', modules[modules.length-1].classList.contains('cm-unmatched-module'), true);

  // --- §16-5 每段最多 3 条一级评论 + 查看入口（章/段统一为"查看 n 条评论"）---
  var overThree = $$('.cm-full-module').filter(function(m){
    var link = m.querySelector('.cm-section-link');
    return link && !link.closest('.cm-unmatched-module');
  });
  chk('超过3条的段有查看入口', overThree.length > 100, true);
  // 查看 N 条评论按钮与 AI 卡【展开全部】按钮对齐（PRD §9.3 + Figma 92-13358）
  var linkBtn = overThree[0].querySelector('.cm-section-link');
  chk('查看按钮颜色', getComputedStyle(linkBtn).color, 'rgba(20, 30, 41, 0.64)');
  chk('查看按钮字号12', getComputedStyle(linkBtn).fontSize, '12px');
  chk('查看按钮字重500', getComputedStyle(linkBtn).fontWeight, '500');
  chk('查看按钮行高18', getComputedStyle(linkBtn).lineHeight, '18px');
  chk('查看按钮有chevron-down svg', !!linkBtn.querySelector('svg[viewBox="0 0 10 10"]'), true);
  // 章评与段评入口文案统一为"查看 n 条评论"
  var linkTexts = $$('.cm-full-module:not(.cm-unmatched-module) .cm-section-link').map(function(b){ return b.textContent; });
  chk('章评入口无"本章"', linkTexts.every(function(t){ return t.indexOf('本章') < 0; }), true);
  chk('段评入口无"本段"', linkTexts.every(function(t){ return t.indexOf('本段') < 0; }), true);
  chk('所有入口都是"查看 n 条评论"', linkTexts.every(function(t){ return /^查看\d+条评论$/.test(t); }), true);
  var firstModule = $('.cm-full-module[data-target-id]:not(.cm-unmatched-module)');
  var shown = firstModule ? firstModule.querySelectorAll(':scope > .full-comment').length : 0;
  chk('首段块展示前3条', shown <= 3, true);

  // --- §16-7 评论卡片：对象/头像/昵称/正文/回复入口 ---
  var fc = $('.cm-full-module .full-comment');
  chk('评论有头像', !!fc.querySelector('.av'), true);
  // 随机用户头像：本地 avatars/aNN.webp，按 guid 哈希稳定分配（同一读者始终同一张）
  var avImgs = $$('.cm-item .av .av-img');
  chk('头像已挂图片', avImgs.length > 50, true);
  chk('头像图路径合法', avImgs.every(function(im){ return /^avatars\/a(0[1-9]|[1-5][0-9]|6[0-4])\.webp$/.test(im.getAttribute('src')); }), true);
  chk('头像图真实加载', Array.prototype.filter.call(document.images, function(im){ return /avatars\//.test(im.src) && im.complete && im.naturalWidth > 0; }).length > 10, true);
  chk('头像有兜底首字', $$('.cm-item .av').every(function(el){ return el.childNodes.length > 1 || el.textContent.length > 0; }), true);
  var guidsSame = $$('.cm-item .av').slice(0, 60).map(function(el){ return el.getAttribute('data-guid') + '=>' + (el.querySelector('.av-img')||{}).getAttribute && el.querySelector('.av-img').getAttribute('src'); });
  chk('同guid头像稳定', (function(){
    var m = {};
    for(var i=0;i<guidsSame.length;i++){ var p = guidsSame[i].split('=>'); if(!p[0]) continue; if(m[p[0]] && m[p[0]]!==p[1]) return false; m[p[0]] = p[1]; }
    return true;
  })(), true);
  chk('头像圆形裁切', getComputedStyle($('.cm-item .av')).borderRadius, '50%');
  chk('评论有昵称', fc.querySelector('.nm').textContent.length > 0, true);
  chk('评论有正文', fc.querySelector('.content').textContent.length > 0, true);
  chk('评论正文字号14', getComputedStyle(fc.querySelector('.content')).fontSize, '14px');
  // 占位符文案（PRD §16-13）
  chk('输入框占位符', $('#cmInput').getAttribute('placeholder'), '作者有话说');
  // fn 脚注标记清洗（PRD §9.1）：全页所有评论正文都不应出现 [fn= 字样
  chk('正文无fn标记', $$('.content').every(function(el){ return el.textContent.indexOf('[fn=') < 0; }), true);
  chk('有回复的评论有展开入口', $$('.sub-toggle').length > 100, true);
  chk('楼中楼默认收起', $$('.cm-sub[style*="display: none"], .cm-sub[style*="display:none"]').length === $$('.cm-sub').length, true);
  // --- 需求6 评论底部操作：日期 + IP地址 + 评论 + 点赞"赞" + 点赞数 + ··· ---
  var metaLeft = fc.querySelector('.cm-meta-left').textContent;
  chk('评论底部含日期', /月.*日/.test(metaLeft), true);
  chk('评论底部含IP地址', metaLeft.indexOf('IP地址') >= 0, true);
  chk('点赞无赞字', fc.querySelector('.cm-meta-like b'), null);
  chk('点赞数字在按钮内', (fc.querySelector('.cm-meta-like .cm-meta-like-count')||{parentElement:{className:''}}).parentElement.className.indexOf('cm-meta-like') >= 0, true);
  // 点赞数颜色与点赞图标一致（Figma 80-43884：rgba(20,30,41,0.34)）
  chk('点赞数颜色同图标', getComputedStyle(fc.querySelector('.cm-meta-like-count')).color, 'rgba(20, 30, 41, 0.34)');
  chk('评论底部含更多', !!fc.querySelector('.cm-meta-more svg'), true);
  // --- §17 灵感便签：操作栏 plus-textpart 按钮 + tooltip + 便签（Figma 80-43883 / 98-14975）---
  var noteBtn = fc.querySelector('.cm-meta-note');
  chk('操作栏有便签按钮', !!noteBtn, true);
  var actionsRow = fc.querySelector('.cm-meta-actions');
  chk('便签按钮在评论按钮前', actionsRow.children[0].className.indexOf('cm-meta-note') >= 0 && actionsRow.children[1].className.indexOf('cm-meta-comment') >= 0, true);
  chk('便签按钮有data-cid', noteBtn.hasAttribute('data-cid') && !!noteBtn.getAttribute('data-cid'), true);
  // hover tooltip：300ms 后显示「存为灵感便签」
  noteBtn.dispatchEvent(new MouseEvent('mouseover', {bubbles: true}));
  await wait(400);
  var tip = document.getElementById('cmTooltip');
  chk('hover显示tooltip', tip && tip.style.display === 'block' && tip.textContent === '存为灵感便签', true);
  noteBtn.dispatchEvent(new MouseEvent('mouseout', {bubbles: true}));
  chk('移开隐藏tooltip', tip.style.display === 'none', true);
  // 点击：tooltip「已保存」+ 创建便签
  chk('初始无便签', $$('.cm-note').length, 0);
  noteBtn.click();
  chk('点击后tooltip已保存', tip.style.display === 'block' && tip.textContent === '已保存', true);
  chk('点击后出现便签', $$('.cm-note').length, 1);
  // 便签内容与样式（PRD §17.2.4：正文在前 + 空行 + ——用户{guid}在…的评论）
  var noteEl = $('.cm-note');
  var noteCs = getComputedStyle(noteEl);
  var noteBody = noteEl.querySelector('.cm-note-body');
  var bodyText = noteBody.textContent;
  var guid = noteBtn.getAttribute('data-guid');
  var sigIdx = bodyText.indexOf('——用户' + guid);
  chk('便签内容含破折号用户签名', sigIdx >= 0, true);
  // 正文（评论前 30 字）出现在签名之前
  var body30 = (fc.querySelector('.content').textContent || '').slice(0, 30);
  var bodyIdx = bodyText.indexOf(body30);
  chk('正文在签名之前', bodyIdx >= 0 && bodyIdx < sigIdx, true);
  chk('便签宽263', noteCs.width, '263px');
  chk('便签高227', noteCs.height, '227px');
  chk('便签黄底', noteCs.backgroundColor, 'rgb(255, 246, 186)');
  chk('便签内容区滚动', getComputedStyle(noteBody).overflowY, 'auto');
  chk('便签置顶z-index', parseInt(noteCs.zIndex) >= 99999, true);
  chk('便签在左上角', parseFloat(noteEl.style.left) <= 16 && parseFloat(noteEl.style.top) <= 16, true);
  // 重复点击：不重复创建
  noteBtn.click();
  chk('重复点击不重建', $$('.cm-note').length, 1);
  // Bug 修复：关闭便签后，同一评论可重新打开便签
  noteEl.querySelector('.cm-note-close').click();
  chk('关闭后便签清空', $$('.cm-note').length, 0);
  noteBtn.click();
  chk('关闭后可重新打开', $$('.cm-note').length, 1);
  noteEl = $('.cm-note');   // 重新获取新便签引用（后续断言使用）
  // 第二个便签：偏移叠放
  var noteBtn2 = $$('.cm-meta-note')[1];
  noteBtn2.click();
  var note2 = $$('.cm-note')[1];
  chk('第二便签偏移叠放', parseFloat(note2.style.left) - parseFloat(noteEl.style.left) >= 16, true);
  // 拖动：pointerdown/move/up 后位置改变
  var head = noteEl.querySelector('.cm-note-head');
  var before = {left: parseFloat(noteEl.style.left), top: parseFloat(noteEl.style.top)};
  head.dispatchEvent(new PointerEvent('pointerdown', {bubbles: true, clientX: 100, clientY: 100}));
  head.dispatchEvent(new PointerEvent('pointermove', {bubbles: true, clientX: 180, clientY: 140}));
  head.dispatchEvent(new PointerEvent('pointerup', {bubbles: true}));
  var after = {left: parseFloat(noteEl.style.left), top: parseFloat(noteEl.style.top)};
  chk('便签可拖动', after.left !== before.left || after.top !== before.top, true);
  // 便签标题栏只有 drag + close（MVP 演示版，去掉 plus-circle 新建按钮，PRD §17.2）
  chk('便签无新建按钮', !!noteEl.querySelector('.cm-note-new'), false);
  chk('便签无拖动手柄', !!noteEl.querySelector('.cm-note-drag'), false);
  chk('便签有关闭按钮', !!noteEl.querySelector('.cm-note-close'), true);
  chk('关闭按钮在右上角', getComputedStyle(noteEl.querySelector('.cm-note-head')).justifyContent, 'flex-end');
  // 操作栏图标（Figma 107-9285 下载的真实 SVG：16×16、fill #141E29 + fill-opacity 0.34）
  chk('操作栏图标尺寸16px', getComputedStyle($('.cm-meta-actions svg')).width, '16px');
  chk('操作栏图标fill色', $('.cm-meta-note svg path').getAttribute('fill'), '#141E29');
  chk('操作栏图标透明度', $('.cm-meta-note svg path').getAttribute('fill-opacity'), '0.34');
  // 关闭便签
  note2.querySelector('.cm-note-close').click();
  chk('关闭便签移除', $$('.cm-note').length, 1);
  // 便签内容可编辑（PRD §17.2.6）：contenteditable + 点击聚焦 + 可修改
  chk('便签内容区可编辑', noteEl.querySelector('.cm-note-body').getAttribute('contenteditable'), 'true');
  noteEl.querySelector('.cm-note-body').focus();
  chk('点击正文聚焦编辑', document.activeElement === noteEl.querySelector('.cm-note-body'), true);
  noteEl.querySelector('.cm-note-body').textContent = '编辑后的内容';
  chk('编辑内容生效', noteEl.querySelector('.cm-note-body').textContent, '编辑后的内容');
  await wait(1600);   // 等 tooltip「已保存」自动消失
  chk('tooltip自动消失', tip.style.display === 'none', true);
  // 盟主徽章：guid 尾号 56 的用户在 nickname 后渲染盟主 SVG（PRD §9.2 MVP mock 数据）
  var badges = $$('.cm-user-badge');
  chk('有盟主徽章用户', badges.length >= 10, true);
  chk('盟主徽章含svg', badges[0].querySelector('svg[aria-label="盟主"]') !== null, true);
  chk('盟主徽章尺寸', getComputedStyle(badges[0].querySelector('svg')).width, '39px');
  // 昵称-徽章间距 4px（Figma 105-9087 UserInfo/Primary gap=4px，由 nm-row flex gap 承担）
  var badgeRow = badges[0].closest('.nm-row');
  var nmEl = badgeRow.querySelector('.nm');
  chk('昵称徽章间距0px', getComputedStyle(badgeRow).gap, '0px');
  chk('昵称徽章实际间距', Math.round(badges[0].getBoundingClientRect().left - nmEl.getBoundingClientRect().right), 0);
  // 昵称宽度 hug（Figma 105-9089：TEXT sizing horizontal=hug，无 max-width 约束）
  chk('昵称宽度hug', getComputedStyle(nmEl).maxWidth, 'none');
  chk('更多为Figma三点', fc.querySelector('.cm-meta-more svg').getAttribute('viewBox'), '0 0 16 16');
  chk('评论按钮为Figma评论', !!fc.querySelector('.cm-meta-comment svg path'), true);
  chk('点赞按钮为Figma拇指', !!fc.querySelector('.cm-meta-like svg path'), true);

  // --- §16-3 点击段气泡 → 单对象视图全部一级评论 ---
  $('#cmList').scrollTop = 200;
  $('.para-bubble[data-idx="17"]').click();
  chk('单对象视图列表自动滚到顶', $('#cmList').scrollTop, 0);
  chk('单对象视图态', $('#cmDrawer').classList.contains('parasec'), true);
  // 单对象视图：cm-tags 与 wrapper 都不显示（避免空 34px min-height 撑出空白）
  chk('单对象视图标签区隐藏', getComputedStyle($('#cmTags')).display, 'none');
  chk('单对象视图标签wrapper隐藏', getComputedStyle(document.querySelector('.cm-tags-wrap')).display, 'none');
  chk('段17计数(一级+回复)', $('#cmCount').textContent, '257条');
  chk('段17全部一级评论', $$('.cm-list > .paragraph-comment').length, 193);
  // 零赞评论只显示图标、不显示数字（Figma：数字=0 仅图标）
  var zeroLike = $$('.cm-list .cm-meta-like').filter(function(el){ return !el.querySelector('.cm-meta-like-count'); });
  chk('零赞仅图标无数字', zeroLike.length > 0, true);
  chk('段17高亮', ($('.para.active')||{dataset:{}}).dataset.idx, '17');
  chk('返回全部评论按钮', !!$('.cm-quote-back'), true);
  // 楼中楼展开/收起
  var tg = $('.cm-list .sub-toggle');
  if(tg){
    tg.click();
chk('楼中楼展开', tg.parentElement.querySelector('.cm-sub').style.display !== 'none', true);
  // 二级评论头像应与一级评论昵称同列对齐（Figma 80-44007 Reply 在父 Body 内，左对齐到父 nickname）
  var replyAv = tg.parentElement.querySelector('.cm-sub .cm-item .av');
  var parNm = tg.parentElement.querySelector('.nm');
  if(replyAv && parNm){
    var diff = Math.abs(replyAv.getBoundingClientRect().left - parNm.getBoundingClientRect().left);
    chk('二级评论对齐一级昵称', diff <= 6, true);
  } else { chk('二级评论对齐一级昵称', '?', 'skip'); }
  tg.click();
    chk('楼中楼再收起', tg.parentElement.querySelector('.cm-sub').style.display === 'none', true);
  }
  // --- §16-17 单对象视图排序（PRD §10.4.4）：最热按一级评论点赞降序 ---
  $('#cmSortHot').click();
  chk('单对象最热tab高亮', $('#cmSortHot').classList.contains('on'), true);
  var objLikes = $$('.cm-list > .paragraph-comment').map(function(el){
    var n = el.querySelector('.cm-meta-like-count');
    return n ? +n.textContent : 0;
  });
  chk('单对象最热点赞降序', objLikes.every(function(v,i){ return i===0 || objLikes[i-1] >= v; }), true);
  chk('单对象最热滚到顶', $('#cmList').scrollTop, 0);
  // 单对象视图 + 最新：楼中楼默认收起 + 显示「展开 N 条回复」按钮（用户澄清）
  $('#cmSortLatest').click();
  chk('单对象最新tab高亮', $('#cmSortLatest').classList.contains('on'), true);
  chk('单对象最新楼中楼收起', $$('.cm-list > .paragraph-comment .cm-sub').every(function(s){ return s.style.display === 'none'; }), true);
  chk('单对象最新按钮为展开', $$('.cm-list > .paragraph-comment .sub-toggle').every(function(t){ return t.textContent.indexOf('展开') >= 0; }), true);
  $('#cmSortDefault').click();
  chk('单对象恢复默认', $('#cmSortDefault').classList.contains('on'), true);
  // 返回全部评论
  $('.cm-quote-back').click();
  chk('返回后聚合视图', $$('.cm-full-module').length, 172);
  // 返回后恢复进入单对象视图前的滚动位置（200），而不是跳到顶部
  chk('返回后恢复原滚动位置', $('#cmList').scrollTop, 200);
  chk('返回后计数', $('#cmCount').textContent, '6830条');

  // --- §16-19 三入口滚动位置保存与恢复（PRD §12.7：列表 + 正文双滚动） ---
  var editorScroll = document.querySelector('.editor-scroll');
  // 入口 1：正文气泡
  $('#cmList').scrollTop = 150; editorScroll.scrollTop = 60;
  await wait(60);
  var expE1 = editorScroll.scrollTop;
  document.querySelector('#paraList .para-bubble').click();
  await wait(120);
  $('.cm-quote-back').click();
  await wait(120);
  chk('气泡入口列表恢复', $('#cmList').scrollTop, 150);
  chk('气泡入口正文恢复', editorScroll.scrollTop, expE1);
  // 入口 2：侧栏引用行
  $('#cmList').scrollTop = 250; editorScroll.scrollTop = 120;
  await wait(60);
  var expE2 = editorScroll.scrollTop;
  $('.cm-reference[data-target-id="0"]').click();
  await wait(120);
  $('.cm-quote-back').click();
  await wait(120);
  chk('引用行入口列表恢复', $('#cmList').scrollTop, 250);
  chk('引用行入口正文恢复', editorScroll.scrollTop, expE2);
  // 入口 3：查看 n 条评论按钮
  $('#cmList').scrollTop = 350; editorScroll.scrollTop = 180;
  await wait(60);
  var expE3 = editorScroll.scrollTop;
  $('.cm-section-link:not([disabled])').click();
  await wait(120);
  $('.cm-quote-back').click();
  await wait(120);
  chk('查看按钮入口列表恢复', $('#cmList').scrollTop, 350);
  chk('查看按钮入口正文恢复', editorScroll.scrollTop, expE3);

  // --- §16-10/11 标签真实筛选 ---
  var tagReal = $$('.cm-tag').filter(function(t){ return t.getAttribute('data-tag') === '这不就是现实/网贷还债太真实'; })[0];
  chk('真实内容标签存在', !!tagReal, true);
  // 标签云以截图/Codex 交接版本为准：自然宽度胶囊流式换行，不使用等宽网格或长标签强制跨行。
  var tagsStyle = getComputedStyle($('#cmTags'));
  chk('标签云使用流式换行', tagsStyle.display, 'flex');
  // 顶部更多按钮：Figma 74-23081 使用 28x28 icon button，文本"···"太硕大
  chk('更多按钮含Figma三点', $$('#cmMoreBtn svg').length > 0, true);
  chk('更多按钮不是文本', $('#cmMoreBtn').textContent.indexOf('···') < 0, true);
  chk('更多按钮28x28', getComputedStyle($('#cmMoreBtn')).width, '28px');
  chk('更多按钮高度28', getComputedStyle($('#cmMoreBtn')).height, '28px');
  // Figma 74-23081：tab list 居左、筛选+更多按钮组居右（space-between），按钮组紧挨无间距
  var sortRight = $('#cmSort').getBoundingClientRect().right;
  var filterLeft = $('#cmFilterBtn').getBoundingClientRect().left;
  var filterRight = $('#cmFilterBtn').getBoundingClientRect().right;
  var moreLeft = $('#cmMoreBtn').getBoundingClientRect().left;
  chk('筛选按钮在tab右侧', filterLeft > sortRight, true);
  chk('更多紧邻筛选右侧', Math.round(moreLeft - filterRight), 0);
  var moreRight = $('#cmMoreBtn').getBoundingClientRect().right;
  chk('按钮组贴右16px', Math.round($('#cmDrawer').getBoundingClientRect().right - moreRight), 16);
  chk('tab间距按Figma8px', getComputedStyle($('#cmSort')).gap, '8px');
  chk('标签云允许自然换行', tagsStyle.flexWrap, 'wrap');
  chk('标签没有长标签特例', $$('.cm-tag-long').length, 0);
  chk('截图标签采用短名称', $$('.cm-tag-label').map(function(el){ return el.textContent; }).indexOf('📚 提及其他作品') >= 0, true);
  chk('建议加精短名称', $$('.cm-tag-label').map(function(el){ return el.textContent; }).indexOf('⭐ 建议加精') >= 0, true);
  chk('表格长标签不直接展示', $$('.cm-tag-label').map(function(el){ return el.textContent; }).indexOf('明确提及其他书籍/作者/其他领域的作品如游戏影视') < 0, true);
  chk('标签胶囊紧凑高度', getComputedStyle($('.cm-tag')).height, '20px');
  chk('标签字号与截图一致', getComputedStyle($('.cm-tag')).fontSize, '11px');
  chk('标签间距紧凑', getComputedStyle($('#cmTags')).gap, '6px');
  // --- 标签条数口径（2026-11-16）：仅"全部"不显示条数（与标题总数口径不同防困惑），其他标签保留 ---
  chk('全部标签无条数', $$('#cmTags .cm-tag[data-tag="全部"] .cm-tag-num').length, 0);
  chk('其他标签保留条数', $$('#cmTags .cm-tag .cm-tag-num').length, 27);
  chk('标签条数与data-count一致', $$('#cmTags .cm-tag').every(function(el){ var n = el.querySelector('.cm-tag-num'); return !n || n.textContent === el.getAttribute('data-count'); }), true);
  // --- §16-18 折叠态选中标签行可见（PRD §11.2.1）---
  var laughTag = $$('.cm-tag').filter(function(t){ return t.getAttribute('data-tag') === '笑死/绷不住'; })[0];
  if(laughTag){
    laughTag.click();              // 选中靠后行的标签
    $('#cmList').scrollTop = 80;   // 向下滚动触发折叠
    $('#cmList').dispatchEvent(new Event('scroll'));
    await wait(300);                // 等 220ms 延迟兜底重校正完成
    chk('折叠高度34px', getComputedStyle($('#cmTags')).height, '34px');
    var onRect = $('.cm-tag.on').getBoundingClientRect();
    var tagsRect = $('#cmTags').getBoundingClientRect();
    chk('折叠态选中行可见', onRect.top >= tagsRect.top - 1 && onRect.bottom <= tagsRect.bottom + 1, true);
    // 行对齐：选中行贴 padding 之下完整显示，上方不露半行
    var padTop = parseFloat(getComputedStyle($('#cmTags')).paddingTop) || 0;
    chk('折叠行对齐无半行', Math.abs(onRect.top - (tagsRect.top + padTop)) <= 1, true);
    // 还原"全部"避免影响后续断言
    var tagAll0 = $$('.cm-tag').filter(function(t){ return t.getAttribute('data-tag') === '全部'; })[0];
    tagAll0.click();
    $('#cmList').scrollTop = 0;
    $('#cmList').dispatchEvent(new Event('scroll'));
  }
  // 列表滚动后标签会收起；悬停应按内容完整展开（覆盖式，不撑开容器布局高度）
  $('#cmList').scrollTop = 80;
  $('#cmList').dispatchEvent(new Event('scroll'));
  var listTopBefore = $('#cmList').getBoundingClientRect().top;
  $('#cmTags').dispatchEvent(new MouseEvent('mouseenter', {bubbles:true}));
  var tagsEl = $('#cmTags');
  var tagBox = tagsEl.getBoundingClientRect();
  var tagLabels = $$('#cmTags .cm-tag-label');
  var lastTag = tagLabels[tagLabels.length - 1];
  chk('悬停标签区完整展开', tagsEl.classList.contains('hover-open'), true);
  // 覆盖式：悬停菜单 absolute 脱离流，不挤压评论列表。用"悬停前后 #cmList.top 不变"
  // 的布局不变性断言（2026-11-16 加固）——原先测 rect.height===34，该读数落在
  // max-height 34→300 过渡中途，慢帧时会测到过渡值（曾偶发 194）导致假失败
  chk('悬停不撑开容器', Math.round($('#cmList').getBoundingClientRect().top - listTopBefore), 0);
  // 覆盖菜单 absolute 定位：在 cm-tags 容器下方，top:100%
  chk('悬停菜单absolute定位', getComputedStyle(tagsEl).position, 'absolute');
  // 末行标签在容器下方且在 max-height 300px 范围内可见（29 标签约 10 行 + padding）
  chk('悬停末行标签未裁切', lastTag.getBoundingClientRect().bottom <= tagBox.bottom + 301, true);
  // 抖动修复：鼠标移入 absolute 菜单（relatedTarget 在 cm-tags 子树内）不收起
  var menuTag = $$('#cmTags .cm-tag')[5];
  tagsEl.dispatchEvent(new MouseEvent('mouseleave', {bubbles:false, relatedTarget: menuTag}));
  chk('鼠标移入菜单不收起', tagsEl.classList.contains('hover-open'), true);
  // 真正离开（relatedTarget 在子树外）才收起
  tagsEl.dispatchEvent(new MouseEvent('mouseleave', {bubbles:false, relatedTarget: document.body}));
  chk('真正离开才收起', !tagsEl.classList.contains('hover-open'), true);
  $('#cmTags').dispatchEvent(new Event('mouseleave'));
  if(tagReal){
    tagReal.click();
    chk('标签选中态', $('.cm-tag.on').getAttribute('data-tag'), '这不就是现实/网贷还债太真实');
    chk('筛选后聚合块变少', $$('.cm-full-module').length < 172, true);
    chk('筛选后仍按段聚合', $$('.cm-full-module').length > 50, true);
    // 筛选后应自动滚到列表顶部（scrolled-to-top 等价于 list.scrollTop === 0）
    chk('筛选后自动滚到顶', $('#cmList').scrollTop, 0);
    // 筛选后不应再显示 AI 卡
    chk('筛选后隐藏AI卡', $$('.cm-ai-card').length, 0);
    var tagAll = $$('.cm-tag').filter(function(t){ return t.getAttribute('data-tag') === '全部'; })[0];
    tagAll.click();
    chk('全部还原', $$('.cm-full-module').length, 172);
    chk('还原后恢复AI卡', $$('.cm-ai-card').length, 1);
  }

  // --- §16-15/16 全部评论排序模式（PRD §10.4.2 / §10.4.3）---
  // 最热：聚合块按对象总评论数从高到低；未匹配仍在最后；AI 卡不显示
  $('#cmSortHot').click();
  chk('最热tab高亮', $('#cmSortHot').classList.contains('on'), true);
  chk('最热滚到顶', $('#cmList').scrollTop, 0);
  chk('最热隐藏AI卡', $$('.cm-ai-card').length, 0);
  var hotMods = $$('.cm-full-module');
  chk('最热聚合块数不变', hotMods.length, 172);
  chk('最热未匹配仍在最后', hotMods[hotMods.length-1].classList.contains('cm-unmatched-module'), true);
  var hotCounts = hotMods.filter(function(m){ return !m.classList.contains('cm-unmatched-module'); }).map(function(m){
    var t = (m.querySelector('.cm-ref-bubble')||{getAttribute:function(){return '';}}).getAttribute('title') || '';
    var mm = t.match(/共 (\d+) 条/);
    return mm ? +mm[1] : 0;
  });
  chk('最热聚合块热度降序', hotCounts.every(function(v,i){ return i===0 || hotCounts[i-1] >= v; }), true);
  // 最新：不按对象聚合，全部一级评论平铺（首屏分页 FLAT_PAGE_SIZE=50 + 触底加载）；AI 卡不显示
  $('#cmSortLatest').click();
  chk('最新tab高亮', $('#cmSortLatest').classList.contains('on'), true);
  chk('最新无聚合块', $$('.cm-full-module').length, 0);
  chk('最新无展开按钮', $$('.cm-section-link').length, 0);
  chk('最新首屏50条', $$('.cm-list > .paragraph-comment').length, 50);
  chk('最新有分页哨兵', !!$('[data-flat-sentinel]'), true);
  chk('最新滚到顶', $('#cmList').scrollTop, 0);
  chk('最新隐藏AI卡', $$('.cm-ai-card').length, 0);
  // 最新模式楼中楼默认收起 + 显示「展开 N 条回复」按钮（用户澄清：与默认/单对象视图一致）
  chk('最新模式楼中楼默认收起', $$('.cm-list > .paragraph-comment .cm-sub').every(function(s){ return s.style.display === 'none'; }), true);
  chk('最新模式按钮文案为展开', $$('.cm-list > .paragraph-comment .sub-toggle').every(function(t){ return t.textContent.indexOf('展开') >= 0; }), true);
  // 原文行复用默认聚合块引用行样式（Figma 80-44095）：带背景、气泡、data-target-id
  var latestRefs = $$('.cm-list > .cm-reference');
  chk('最新有原文引用行', latestRefs.length >= 2, true);
  chk('原文行含"原文："前缀', latestRefs[0].textContent.indexOf('原文：') >= 0, true);
  chk('原文行带data-target-id', latestRefs[0].hasAttribute('data-target-id'), true);
  chk('原文行有计数气泡', latestRefs[0].querySelectorAll('.cm-ref-bubble').length, 1);
  chk('原文行背景同默认', getComputedStyle(latestRefs[0]).backgroundColor, 'rgba(20, 30, 41, 0.04)');
  // 分页加载：通过 window.__flatTest.loadMore() 手动触底加载下一批
  window.__flatTest.loadMore();
  await wait(80);
  chk('最新加载后100条', $$('.cm-list > .paragraph-comment').length, 100);
  // 标签筛选在最新模式下同样生效（flatCache 按 key 重建，分页从 0 开始）
  if(tagReal){
    var beforeTagList = $('#cmList').innerHTML;
    tagReal.click();
    await wait(120);
    chk('最新+标签筛选生效', $('#cmList').innerHTML !== beforeTagList, true);
    var tagAll2 = $$('.cm-tag').filter(function(t){ return t.getAttribute('data-tag') === '全部'; })[0];
    tagAll2.click();
    await wait(120);
  }

  // --- §16-17 长评 tab（PRD §10.4.4）：扁平单条流，按 1 级评论正文字数降序 ---
  chk('长评tab存在', !!$('#cmSortLong'), true);
  chk('长评tab文案', $('#cmSortLong') && $('#cmSortLong').textContent, '长评');
  $('#cmSortLong').click();
  chk('长评tab高亮', $('#cmSortLong').classList.contains('on'), true);
  chk('长评其他tab关闭', !$('#cmSortLatest').classList.contains('on') && !$('#cmSortDefault').classList.contains('on') && !$('#cmSortHot').classList.contains('on'), true);
  chk('长评无聚合块', $$('.cm-full-module').length, 0);
  chk('长评无展开按钮', $$('.cm-section-link').length, 0);
  chk('长评首屏50条', $$('.cm-list > .paragraph-comment').length, 50);
  chk('长评有分页哨兵', !!$('[data-flat-sentinel]'), true);
  chk('长评滚到顶', $('#cmList').scrollTop, 0);
  chk('长评隐藏AI卡', $$('.cm-ai-card').length, 0);
  chk('长评楼中楼默认收起', $$('.cm-list > .paragraph-comment .cm-sub').every(function(s){ return s.style.display === 'none'; }), true);
  chk('长评按钮文案为展开', $$('.cm-list > .paragraph-comment .sub-toggle').every(function(t){ return t.textContent.indexOf('展开') >= 0; }), true);
  // 字数降序：data-len 写入排序键本身（与 sortComments commentLength 同口径，避免 fn 标记清洗带来的噪声）
  var longLens = $$('.cm-list > .paragraph-comment').map(function(el){
    return +(el.getAttribute('data-len') || 0);
  });
  chk('长评字数降序', longLens.every(function(v,i){ return i===0 || longLens[i-1] >= v; }), true);
  chk('长评第一条字数>0', longLens[0] > 0, true);
  chk('长评末尾<=第一条', longLens[longLens.length-1] <= longLens[0], true);
  // 长评与最新顺序应不同（按字数 ≠ 按时间）：存住长评首条内容样本做对照
  var longFirst = (($$('.cm-list > .paragraph-comment')[0].querySelector('.content')||{}).textContent || '').slice(0, 16);
  $('#cmSortLatest').click();
  var latestFirst = (($$('.cm-list > .paragraph-comment')[0].querySelector('.content')||{}).textContent || '').slice(0, 16);
  chk('长评与最新顺序不同', longFirst !== latestFirst, true);
  $('#cmSortLong').click();
  chk('切回长评仍高亮', $('#cmSortLong').classList.contains('on'), true);

  // 切回默认恢复聚合视图与 AI 卡
  $('#cmSortDefault').click();
  chk('默认恢复聚合块', $$('.cm-full-module').length, 172);
  chk('默认恢复AI卡', $$('.cm-ai-card').length, 1);
  chk('默认tab高亮', $('#cmSortDefault').classList.contains('on'), true);

  // --- §16-8 热度三档配色（PRD §8.4）：正文气泡与侧栏 ref-bubble 共用阈值 ---
  chk('章评气泡(630)红档', $('#chapBubble').classList.contains('lv-red'), true);
  chk('章评气泡红色', getComputedStyle($('#chapBubble')).color, 'rgb(255, 59, 79)');
  var pb0 = $('.para-bubble[data-idx="0"]');   // 105 条
  var pb2 = $('.para-bubble[data-idx="2"]');   // 98 条
  var pb1 = $('.para-bubble[data-idx="1"]');   // 21 条
  chk('段0(105)红档', pb0.classList.contains('lv-red'), true);
  chk('段2(98)琥珀档', pb2.classList.contains('lv-amber'), true);
  chk('段1(21)灰档', pb1.classList.contains('lv-mute'), true);
  chk('段0正文气泡红色', getComputedStyle(pb0).color, 'rgb(255, 59, 79)');
  chk('段2正文气泡琥珀色', getComputedStyle(pb2).color, 'rgb(200, 122, 22)');
  chk('段1正文气泡灰色', getComputedStyle(pb1).color, 'rgb(111, 115, 122)');
  // 侧栏引用行计数气泡同档（默认聚合视图下）
  var rb0 = $('.cm-ref-bubble[data-target-id="0"]');
  var rb2 = $('.cm-ref-bubble[data-target-id="2"]');
  var rb1 = $('.cm-ref-bubble[data-target-id="1"]');
  chk('侧栏对象0红档', rb0.classList.contains('lv-red'), true);
  chk('侧栏对象2琥珀档', rb2.classList.contains('lv-amber'), true);
  chk('侧栏对象1灰档', rb1.classList.contains('lv-mute'), true);
  chk('侧栏对象0红色', getComputedStyle(rb0).color, 'rgb(255, 59, 79)');
  chk('侧栏对象0红描边', getComputedStyle(rb0).borderColor, 'rgb(255, 59, 79)');
  chk('侧栏对象2琥珀描边', getComputedStyle(rb2).borderColor, 'rgb(200, 122, 22)');
  // 双端档位一致性：同一 targetId 在正文与侧栏档位相同
  var sameTier = [0,1,2].every(function(i){
    var p = $('.para-bubble[data-idx="'+i+'"]');
    var r = $('.cm-ref-bubble[data-target-id="'+i+'"]');
    var pc = (p.className.match(/lv-\S+/)||[''])[0];
    var rc = (r.className.match(/lv-\S+/)||[''])[0];
    return pc === rc && pc;
  });
  chk('双端热度档位一致', sameTier, true);

  // --- §16-8 hover 评论对象：滚动定位 + 临时高亮（hover intent：150ms 观察窗后触发） ---
  var ref0 = $('.cm-reference[data-target-id="0"]');
  ref0.dispatchEvent(new MouseEvent('mouseenter', {clientX: 10, clientY: 10}));
  await wait(250);
  chk('hover临时高亮', $$('.para.hover-preview').length, 1);
  chk('hover不改筛选状态', !$('#cmDrawer').classList.contains('parasec'), true);
  ref0.dispatchEvent(new MouseEvent('mouseleave'));
  chk('离开后高亮清除', $$('.para.hover-preview').length, 0);
  // 扫过防误触（PRD §13.1.1）：观察窗内位移 > 20px 不触发滚动定位
  var ref1 = $('.cm-reference[data-target-id="1"]') || ref0;
  ref1.dispatchEvent(new MouseEvent('mouseenter', {clientX: 10, clientY: 10}));
  ref1.dispatchEvent(new MouseEvent('mousemove', {clientX: 120, clientY: 80}));
  await wait(250);
  chk('扫过不触发滚动定位', $$('.para.hover-preview').length, 0);
  ref1.dispatchEvent(new MouseEvent('mouseleave'));

  // --- §16-9 点击评论对象 → 单对象视图 ---
  $('.cm-reference[data-target-id="0"]').click();
  chk('点击进单对象视图', $('#cmDrawer').classList.contains('parasec'), true);
  chk('对象0计数', $('#cmCount').textContent, '105条');
  $$('.para').length && null;
  chk('对象0高亮', ($('.para.active')||{dataset:{}}).dataset.idx, '0');
  // 需求5: 点击评论对象气泡也要进单对象视图
  $('.cm-quote-back').click();
  var refBubble = $('.cm-ref-bubble[data-target-id="0"]');
  chk('评论对象气泡有 data-target-id', !!refBubble, true);
  chk('评论对象气泡 cursor pointer', getComputedStyle(refBubble).cursor, 'pointer');
  refBubble.click();
  chk('点击气泡进单对象视图', $('#cmDrawer').classList.contains('parasec'), true);
  chk('点击气泡高亮段0', ($('.para.active')||{dataset:{}}).dataset.idx, '0');
  $('.cm-quote-back').click();

  // --- §16-12 刷新后默认打开（reload 由外层统一处理） ---
  chk('右侧图标栏贴右(抽屉开)', Math.round(innerWidth - $('.rightrail').getBoundingClientRect().right), 0);
  $('#cmClose').click();
  chk('图标栏贴右(抽屉关)', Math.round(innerWidth - $('.rightrail').getBoundingClientRect().right), 0);
  chk('关闭后气泡隐藏', getComputedStyle($('.para-bubble')).display, 'none');
  chk('关闭后抽屉宽度0', Math.round($('#cmDrawer').getBoundingClientRect().width), 0);
  $('#rrComments').click();
  chk('重开评论模式', document.body.classList.contains('comment-mode'), true);
  chk('重开后恢复聚合视图', $$('.cm-full-module').length, 172);

  // --- §16-18 hover 菜单 + toast（PRD §18 / Figma 110-10463 / 110-10409 / 110-10381） ---
  chk('筛选按钮存在', !!$('#cmFilterBtn'), true);
  chk('更多按钮存在', !!$('#cmMoreBtn'), true);
  chk('筛选菜单6项', $('#cmFilterWrap').querySelectorAll('.cm-menu-item').length, 6);
  chk('筛选菜单第1项文案', $('#cmFilterWrap').querySelectorAll('.cm-menu-item')[0].textContent, '高粉丝值读者');
  chk('筛选菜单第6项文案', $('#cmFilterWrap').querySelectorAll('.cm-menu-item')[5].textContent, '加精历史');
  chk('更多菜单4项', $('#cmMoreWrap').querySelectorAll('.cm-menu-item').length, 4);
  chk('更多菜单第1项文案', $('#cmMoreWrap').querySelectorAll('.cm-menu-item')[0].textContent, '精选评论设置');
  chk('更多菜单第4项文案', $('#cmMoreWrap').querySelectorAll('.cm-menu-item')[3].textContent, '禁言名单');
  // toolbar menus: click toggles .open; hover no longer opens (PRD v3 click interaction)
  $('#cmFilterWrap').classList.remove('open');
  $('#cmMoreWrap').classList.remove('open');
  // hover does NOT open anymore
  $('#cmFilterWrap').dispatchEvent(new MouseEvent('mouseenter', {bubbles:true}));
  $('#cmMoreWrap').dispatchEvent(new MouseEvent('mouseenter', {bubbles:true}));
  await wait(50);
  chk('hover no-opens filter', $('#cmFilterWrap').classList.contains('open'), false);
  chk('hover no-opens more', $('#cmMoreWrap').classList.contains('open'), false);
  // click filter button -> opens
  $('#cmFilterBtn').click();
  await wait(20);
  chk('click opens filter', $('#cmFilterWrap').classList.contains('open'), true);
  chk('filter popover visible', getComputedStyle($('#cmFilterWrap').querySelector('.cm-popover')).visibility, 'visible');
  chk('filter popover clickable', getComputedStyle($('#cmFilterWrap').querySelector('.cm-popover')).pointerEvents, 'auto');
  // click outside -> closes
  $('#cmList').click();
  await wait(20);
  chk('outside-click closes filter', $('#cmFilterWrap').classList.contains('open'), false);
  // click button toggle: open then click again closes
  $('#cmFilterBtn').click();
  await wait(20);
  chk('filter reopens', $('#cmFilterWrap').classList.contains('open'), true);
  $('#cmFilterBtn').click();
  await wait(20);
  chk('filter toggle closes', $('#cmFilterWrap').classList.contains('open'), false);
  // click item -> toast + wrap closes
  $('#cmFilterBtn').click();
  await wait(20);
  $('#cmFilterWrap').querySelectorAll('.cm-menu-item')[0].click();
  await wait(50);
  chk('filter item routed', $('#cmToast').textContent, '开发中');
  chk('filter item closes wrap', $('#cmFilterWrap').classList.contains('open'), false);
  // more button: same flow
  $('#cmMoreBtn').click();
  await wait(20);
  chk('click opens more', $('#cmMoreWrap').classList.contains('open'), true);
  chk('more popover clickable', getComputedStyle($('#cmMoreWrap').querySelector('.cm-popover')).pointerEvents, 'auto');
  $('#cmMoreWrap').querySelectorAll('.cm-menu-item')[2].click();
  await wait(50);
  chk('more item routed', $('#cmToast').textContent, '开发中');
  chk('more item closes wrap', $('#cmMoreWrap').classList.contains('open'), false);
  // mutual exclusion
  $('#cmFilterBtn').click();
  await wait(20);
  $('#cmMoreBtn').click();
  await wait(20);
  chk('open more closes filter', $('#cmFilterWrap').classList.contains('open'), false);
  chk('more still open', $('#cmMoreWrap').classList.contains('open'), true);
  // cleanup
  $('#cmList').click();
  await wait(20);

  // 头像菜单：hover 头像触发浮动 popover
  var av = $$('.cm-item .av')[0];
  var guid = av.getAttribute('data-guid') || '';
  av.dispatchEvent(new MouseEvent('mouseover', {bubbles:true}));
  await wait(50);
  var popover = $('#cmAvPopover');
  chk('头像popover打开', popover.getAttribute('data-open') === '1', true);
  chk('头像popover承载guid', popover.dataset.guid, guid);
  chk('头像菜单2项', popover.querySelectorAll('.cm-menu-item').length, 2);
  chk('头像菜单第1项文案', popover.querySelectorAll('.cm-menu-item')[0].textContent, '查看此读者全部评论');
  chk('头像菜单第2项文案', popover.querySelectorAll('.cm-menu-item')[1].textContent, '禁言');
  popover.querySelectorAll('.cm-menu-item')[1].click();
  await wait(50);
  chk('禁言菜单走toast', $('#cmToast').textContent, '开发中');

  // 「查看此读者全部评论」MVP 阶段统一 toast「开发中」（不再进入读者视图）
  popover.querySelectorAll('.cm-menu-item')[0].click();
  await wait(50);
  chk('查看此读者全部评论走toast', $('#cmToast').textContent, '开发中');
  chk('查看此读者全部评论未进usersec', $('#cmDrawer').classList.contains('usersec'), false);

  // 头像菜单宽度固定 160（Figma 110-10381 设计宽度）
  chk('头像菜单宽度160', getComputedStyle(popover).width, '160px');

  // 输入框显示规则：默认全部评论视图隐藏；单段视图（parasec）显示
  chk('默认全部视图input隐藏', getComputedStyle($('.cm-input')).display, 'none');
  // 触发单段视图（点击段0引用）来验证 input 显示
  var firstParaBubble = $('.para-bubble[data-idx="0"]');
  if(firstParaBubble){
    firstParaBubble.click();
    await wait(80);
    chk('单段视图input显示', getComputedStyle($('.cm-input')).display, 'flex');
    $('.cm-quote-back').click();
    await wait(80);
    chk('返回全部视图input再隐藏', getComputedStyle($('.cm-input')).display, 'none');
  }

  // --- 多章节切换：目录点击 → 整章替换正文/评论/AI 卡（玄鉴仙族_相累）---
  var ch2Item = $('.lp-item[data-cid="ch2"]');
  chk('目录有玄鉴仙族章节', !!ch2Item, true);
  if(ch2Item){
    ch2Item.click();
    await wait(600);   // 等章节正文渲染 + comment-data-ch2.json 异步加载
    chk('切换后标题更新', $('#chapTitle').textContent, '第一千五百八十七章 相累');
    chk('切换后发布时间更新', $('#chapPublishedAt').textContent, '2026-09-05 20:20');
    chk('切换后总条数', $('#cmCount').textContent, '2690条');
    chk('切换后段评总数', $('#chapSecTotal').textContent, '2571');
    chk('切换后章评气泡119', $('#chapBubble').textContent, '119');
    chk('切换后段落重渲染', $$('.para').length, 69);
    chk('切换后有段评气泡', $$('.para-bubble').length, 62);
    chk('切换后AI卡是ch2小结', ($('.cm-ai-body')||{textContent:''}).textContent.indexOf('设定解释章') >= 0, true);
    chk('切换后目录高亮迁移', $('.lp-item.active').getAttribute('data-cid'), 'ch2');
    chk('ch2聚合块77', $$('.cm-full-module').length, 77);
    chk('ch2含未匹配模块', $$('.cm-unmatched-module').length, 14);
    chk('ch2章评模块计数119', ($('.cm-full-module[data-target-id="-1"] .cm-ref-bubble')||{textContent:''}).textContent, '119');
    // 完整结构：楼中楼 / 真实点赞 / IP属地（起点后台导出）
    // 聚合视图每模块仅渲染前 3 条一级评论，可见楼中楼按钮数量有限，断言存在即可
    chk('ch2有楼中楼入口', $$('.cm-list .sub-toggle').length > 0, true);
    chk('ch2有真实点赞数', $$('.cm-list .cm-meta-like-count').some(function(el){ return +el.textContent > 100; }), true);
    chk('ch2显示IP属地', $$('.cm-list .cm-meta-left').some(function(el){ return el.textContent.indexOf('IP属地·') >= 0; }), true);
    // v4 全量打标：内容标签大幅扩容（玩梗吐槽 473/梳理考据 332 一级评论口径）
    var ch2Tags = $$('#cmTags .cm-tag').map(function(t){ return t.textContent.trim(); });
    chk('ch2标签总数27', ch2Tags.length, 27);
    chk('ch2含玩梗吐槽标签', ch2Tags.some(function(t){ return t.indexOf('玩梗吐槽') >= 0; }), true);
    chk('ch2含梳理考据标签', ch2Tags.some(function(t){ return t.indexOf('梳理/考据设定') >= 0; }), true);
    // 最热/最新/长评在 ch2 下同样可用
    $('#cmSortHot').click();
    await wait(150);
    chk('ch2最热tab高亮', $('#cmSortHot').classList.contains('on'), true);
    $('#cmSortLatest').click();
    await wait(150);
    chk('ch2最新首屏50条', $$('.cm-list > .paragraph-comment').length, 50);
    $('#cmSortDefault').click();
    await wait(150);
    // 切回第1章：恢复聚合视图与全部计数
    $('.lp-item[data-cid="ch1"]').click();
    await wait(600);
    chk('切回后标题恢复', $('#chapTitle').textContent, '第1章 面试');
    chk('切回后总条数恢复', $('#cmCount').textContent, '6830条');
    chk('切回后聚合块172', $$('.cm-full-module').length, 172);
    chk('切回后AI卡恢复ch1', ($('.cm-ai-body')||{textContent:''}).textContent.indexOf('第一章的核心反馈') >= 0, true);
    chk('切回后目录高亮恢复', $('.lp-item.active').getAttribute('data-cid'), 'ch1');
    chk('切回后段评总数恢复', $('#chapSecTotal').textContent, '6098');
  }

  // --- 多章节切换：夜无疆_杀穿诸敌（ch3，2026-10-13 接入）---
  // 数据口径：58 列合体 CSV（outputs/29874241704035808），1968 主评 + 588 回复；
  // 章评 483 = 标题节点(sid=-1,195) + 章末"本章说"(sid=0,288)；未匹配 10 块
  // = 9 个 txt 缺失的短对话行 sid + 混入他章的 sid=-110
  var ch3Item = $('.lp-item[data-cid="ch3"]');
  chk('目录有夜无疆章节', !!ch3Item, true);
  if(ch3Item){
    ch3Item.click();
    await wait(600);   // 等章节正文渲染 + comment-data-ch3.json 异步加载
    chk('ch3切换后标题更新', $('#chapTitle').textContent, '第809章 杀穿诸敌');
    chk('ch3切换后发布时间更新', $('#chapPublishedAt').textContent, '2026-09-06 01:54');
    chk('ch3切换后总条数', $('#cmCount').textContent, '2556条');
    chk('ch3切换后段评总数', $('#chapSecTotal').textContent, '2073');
    chk('ch3切换后章评气泡483', $('#chapBubble').textContent, '483');
    chk('ch3切换后段落重渲染', $$('.para').length, 167);
    chk('ch3切换后有段评气泡', $$('.para-bubble').length, 139);
    chk('ch3切换后AI卡是ch3小结', ($('.cm-ai-body')||{textContent:''}).textContent.indexOf('全化身') >= 0, true);
    chk('ch3切换后目录高亮迁移', $('.lp-item.active').getAttribute('data-cid'), 'ch3');
    chk('ch3聚合块150', $$('.cm-full-module').length, 150);
    chk('ch3含未匹配模块', $$('.cm-unmatched-module').length, 10);
    chk('ch3章评模块计数483', ($('.cm-full-module[data-target-id="-1"] .cm-ref-bubble')||{textContent:''}).textContent, '483');
    chk('ch3有楼中楼入口', $$('.cm-list .sub-toggle').length > 0, true);
    chk('ch3有真实点赞数', $$('.cm-list .cm-meta-like-count').some(function(el){ return +el.textContent > 100; }), true);
    chk('ch3显示IP属地', $$('.cm-list .cm-meta-left').some(function(el){ return el.textContent.indexOf('IP属地·') >= 0; }), true);
    var ch3Tags = $$('#cmTags .cm-tag').map(function(t){ return t.textContent.trim(); });
    chk('ch3标签总数30', ch3Tags.length, 30);
    chk('ch3含催更短名标签', ch3Tags.some(function(t){ return t.indexOf('催更/嫌更新慢') >= 0; }), true);
    chk('ch3含玩梗吐槽标签', ch3Tags.some(function(t){ return t.indexOf('玩梗吐槽') >= 0; }), true);
    // ch3 标签筛选：选"看得爽/战斗爽"后聚合视图收窄
    var ch3TagEl = $$('#cmTags .cm-tag').filter(function(t){ return t.textContent.indexOf('看得爽/战斗爽') >= 0; })[0];
    if(ch3TagEl){
      ch3TagEl.click();
      await wait(200);
      chk('ch3标签筛选生效', $$('.cm-full-module').length < 150, true);
      $('#cmTags .cm-tag').click();   // "全部"还原
      await wait(200);
      chk('ch3标签筛选还原', $$('.cm-full-module').length, 150);
    }
    // 切回第1章：恢复
    $('.lp-item[data-cid="ch1"]').click();
    await wait(600);
    chk('ch3切回后标题恢复', $('#chapTitle').textContent, '第1章 面试');
    chk('ch3切回后总条数恢复', $('#cmCount').textContent, '6830条');
    chk('ch3切回后目录高亮恢复', $('.lp-item.active').getAttribute('data-cid'), 'ch1');
  }

  // --- 多章节切换：廓晋_涨水（中）（ch4，2026-10-13 接入）---
  // 数据口径：58 列合体 CSV（outputs/34842126904292008），1151 主评 + 949 回复；
  // 章评 66 = 标题节点(sid=-1,36) + 章末"本章说"(sid=0,30)；未匹配 2 块
  // = txt 缺失的短对话行 sid=13("确实很得用。")/20("刘乘点点头。")；
  // 内容标签与固定标签同名（建议/好评/捉虫/疑问）已在 build 时合并进固定标签
  var ch4Item = $('.lp-item[data-cid="ch4"]');
  chk('目录有廓晋章节', !!ch4Item, true);
  if(ch4Item){
    ch4Item.click();
    await wait(600);   // 等章节正文渲染 + comment-data-ch4.json 异步加载
    chk('ch4切换后标题更新', $('#chapTitle').textContent, '第4章 涨水（中）');
    chk('ch4切换后发布时间更新', $('#chapPublishedAt').textContent, '2026-09-06 00:02');
    chk('ch4切换后总条数', $('#cmCount').textContent, '2100条');
    chk('ch4切换后段评总数', $('#chapSecTotal').textContent, '2034');
    chk('ch4切换后章评气泡66', $('#chapBubble').textContent, '66');
    chk('ch4切换后段落重渲染', $$('.para').length, 60);
    chk('ch4切换后有段评气泡', $$('.para-bubble').length, 60);
    chk('ch4切换后AI卡是ch4小结', ($('.cm-ai-body')||{textContent:''}).textContent.indexOf('考据章') >= 0, true);
    chk('ch4切换后目录高亮迁移', $('.lp-item.active').getAttribute('data-cid'), 'ch4');
    chk('ch4聚合块63', $$('.cm-full-module').length, 63);
    chk('ch4含未匹配模块', $$('.cm-unmatched-module').length, 2);
    chk('ch4章评模块计数66', ($('.cm-full-module[data-target-id="-1"] .cm-ref-bubble')||{textContent:''}).textContent, '66');
    chk('ch4有楼中楼入口', $$('.cm-list .sub-toggle').length > 0, true);
    chk('ch4有真实点赞数', $$('.cm-list .cm-meta-like-count').some(function(el){ return +el.textContent > 100; }), true);
    chk('ch4显示IP属地', $$('.cm-list .cm-meta-left').some(function(el){ return el.textContent.indexOf('IP属地·') >= 0; }), true);
    var ch4Tags = $$('#cmTags .cm-tag').map(function(t){ return t.textContent.trim(); });
    chk('ch4标签总数20', ch4Tags.length, 20);
    chk('ch4含考据史实短名标签', ch4Tags.some(function(t){ return t.indexOf('梳理/考据史实') >= 0; }), true);
    chk('ch4含玩梗吐槽标签', ch4Tags.some(function(t){ return t.indexOf('玩梗吐槽') >= 0; }), true);
    // ch4 标签筛选：选"关心作者身体"后聚合视图收窄
    var ch4TagEl = $$('#cmTags .cm-tag').filter(function(t){ return t.textContent.indexOf('关心作者身体') >= 0; })[0];
    if(ch4TagEl){
      ch4TagEl.click();
      await wait(200);
      chk('ch4标签筛选生效', $$('.cm-full-module').length < 63, true);
      $('#cmTags .cm-tag').click();   // "全部"还原
      await wait(200);
      chk('ch4标签筛选还原', $$('.cm-full-module').length, 63);
    }
    // 切回第1章：恢复
    $('.lp-item[data-cid="ch1"]').click();
    await wait(600);
    chk('ch4切回后标题恢复', $('#chapTitle').textContent, '第1章 面试');
    chk('ch4切回后总条数恢复', $('#cmCount').textContent, '6830条');
    chk('ch4切回后目录高亮恢复', $('.lp-item.active').getAttribute('data-cid'), 'ch1');
  }

  // --- 多章节切换：剑烛大荒_小章居士（ch5，2026-10-13 接入）---
  // 数据口径：58 列合体 CSV（outputs/35626462603382207），1539 主评 + 415 回复（2 孤儿）；
  // 章评 106 = 标题节点(sid=-1,67) + 章末"本章说"(sid=0,39)；
  // 103 段 = 96 正文行(剔除 6 行广告) + 1 行内切分(sid33) + 6 个 quote 注入缺失段
  // （sid18"朏朏"/25"小章居士沉默了。"/51"你这人有点意思。"/67"章羌叹了口气道："
  // /96"小章居士在家吗？"/105"PS：周末已是单更。"）；未匹配 0 块
  var ch5Item = $('.lp-item[data-cid="ch5"]');
  chk('目录有剑烛大荒章节', !!ch5Item, true);
  if(ch5Item){
    ch5Item.click();
    await wait(600);   // 等章节正文渲染 + comment-data-ch5.json 异步加载
    chk('ch5切换后标题更新', $('#chapTitle').textContent, '第十一章 小章居士');
    chk('ch5切换后发布时间更新', $('#chapPublishedAt').textContent, '2026-09-05 12:30');
    chk('ch5切换后总条数', $('#cmCount').textContent, '1954条');
    chk('ch5切换后段评总数', $('#chapSecTotal').textContent, '1848');
    chk('ch5切换后章评气泡106', $('#chapBubble').textContent, '106');
    chk('ch5切换后段落重渲染', $$('.para').length, 103);
    chk('ch5切换后有段评气泡', $$('.para-bubble').length, 80);
    chk('ch5切换后AI卡是ch5小结', ($('.cm-ai-body')||{textContent:''}).textContent.indexOf('太监作者 vs 较真书友') >= 0, true);
    chk('ch5切换后目录高亮迁移', $('.lp-item.active').getAttribute('data-cid'), 'ch5');
    chk('ch5聚合块81', $$('.cm-full-module').length, 81);
    chk('ch5无未匹配模块', $$('.cm-unmatched-module').length, 0);
    chk('ch5章评模块计数106', ($('.cm-full-module[data-target-id="-1"] .cm-ref-bubble')||{textContent:''}).textContent, '106');
    chk('ch5有楼中楼入口', $$('.cm-list .sub-toggle').length > 0, true);
    chk('ch5有真实点赞数', $$('.cm-list .cm-meta-like-count').some(function(el){ return +el.textContent > 100; }), true);
    chk('ch5显示IP属地', $$('.cm-list .cm-meta-left').some(function(el){ return el.textContent.indexOf('IP属地·') >= 0; }), true);
    // 注入段落：章末 PS（sid105，157 条评论挂在上面）与缺失对话行（sid96）
    chk('ch5含PS段落', $$('.para').some(function(el){ return el.textContent.indexOf('PS：周末已是单更。') >= 0; }), true);
    chk('ch5含注入对话行', $$('.para').some(function(el){ return el.textContent.indexOf('小章居士在家吗？') >= 0; }), true);
    chk('ch5无广告残留', $$('.para').some(function(el){ return el.textContent.indexOf('冷艳女帝') >= 0; }), false);
    chk('ch5行内切分段', $$('.para').some(function(el){ return el.textContent.indexOf('一遍，然后道：') === 0; }), true);
    var ch5Tags = $$('#cmTags .cm-tag').map(function(t){ return t.textContent.trim(); });
    chk('ch5标签总数14', ch5Tags.length, 14);
    chk('ch5含玩梗调侃标签', ch5Tags.some(function(t){ return t.indexOf('玩梗调侃') >= 0; }), true);
    chk('ch5含催更太监话题短名标签', ch5Tags.some(function(t){ return t.indexOf('催更/太监话题') >= 0; }), true);
    chk('ch5含梳理考据短名标签', ch5Tags.some(function(t){ return t.indexOf('梳理/考据设定') >= 0; }), true);
    // ch5 标签筛选：选"提及其他作者"后聚合视图收窄
    var ch5TagEl = $$('#cmTags .cm-tag').filter(function(t){ return t.textContent.indexOf('提及其他作者') >= 0; })[0];
    if(ch5TagEl){
      ch5TagEl.click();
      await wait(200);
      chk('ch5标签筛选生效', $$('.cm-full-module').length < 81, true);
      $('#cmTags .cm-tag').click();   // "全部"还原
      await wait(200);
      chk('ch5标签筛选还原', $$('.cm-full-module').length, 81);
    }
    // 切回第1章：恢复
    $('.lp-item[data-cid="ch1"]').click();
    await wait(600);
    chk('ch5切回后标题恢复', $('#chapTitle').textContent, '第1章 面试');
    chk('ch5切回后总条数恢复', $('#cmCount').textContent, '6830条');
    chk('ch5切回后目录高亮恢复', $('.lp-item.active').getAttribute('data-cid'), 'ch1');
  }

  // --- 多章节切换：诳言法师的十三试炼_无光之神是为妖（ch6，2026-10-21 接入）---
  // 数据口径：58 列合体 CSV（outputs/35266206004432709），758 主评 + 251 回复（0 孤儿）；
  // 章评 44 = 标题节点(sid=-1,27) + 章末"本章说"(sid=0,17)；
  // 213 段 = md 200 行 + 13 个 quote 注入缺失段（sid 201~220 结尾区，md 比站点少结尾；
  // 含 sid220"原来你一直在我身旁。"97 条评论）；未匹配 2 块（sid=-10 3 条 / sid=-110 1 条，
  // 他章评论）；md 为修订文本（"末路/转修"），锚定用模糊前缀容错、不做 quote 反向修正
  var ch6Item = $('.lp-item[data-cid="ch6"]');
  chk('目录有诳言法师章节', !!ch6Item, true);
  if(ch6Item){
    ch6Item.click();
    await wait(600);   // 等章节正文渲染 + comment-data-ch6.json 异步加载
    chk('ch6切换后标题更新', $('#chapTitle').textContent, '第75章 无光之神是为妖');
    chk('ch6切换后发布时间更新', $('#chapPublishedAt').textContent, '2026-09-06 19:59');
    chk('ch6切换后总条数', $('#cmCount').textContent, '1009条');
    chk('ch6切换后段评总数', $('#chapSecTotal').textContent, '965');
    chk('ch6切换后章评气泡44', $('#chapBubble').textContent, '44');
    chk('ch6切换后段落重渲染', $$('.para').length, 213);
    chk('ch6切换后有段评气泡', $$('.para-bubble').length, 131);
    chk('ch6切换后AI卡是ch6小结', ($('.cm-ai-body')||{textContent:''}).textContent.indexOf('过去篇/回忆回') >= 0, true);
    chk('ch6切换后目录高亮迁移', $('.lp-item.active').getAttribute('data-cid'), 'ch6');
    chk('ch6聚合块134', $$('.cm-full-module').length, 134);
    chk('ch6未匹配模块2', $$('.cm-unmatched-module').length, 2);
    chk('ch6章评模块计数44', ($('.cm-full-module[data-target-id="-1"] .cm-ref-bubble')||{textContent:''}).textContent, '44');
    chk('ch6有楼中楼入口', $$('.cm-list .sub-toggle').length > 0, true);
    chk('ch6有真实点赞数', $$('.cm-list .cm-meta-like-count').some(function(el){ return +el.textContent > 100; }), true);
    chk('ch6显示IP属地', $$('.cm-list .cm-meta-left').some(function(el){ return el.textContent.indexOf('IP属地·') >= 0; }), true);
    // 注入结尾段：sid220（97 条评论挂载）；md 修订文本保留（"末路"不被站点 quote"陌路"反向覆盖）
    chk('ch6含注入结尾段', $$('.para').some(function(el){ return el.textContent.indexOf('原来你一直在我身旁。') >= 0; }), true);
    chk('ch6含修订末路文本', $$('.para').some(function(el){ return el.textContent.indexOf('神也会迎来末路') >= 0; }), true);
    chk('ch6无站点错字残留', $$('.para').some(function(el){ return el.textContent.indexOf('神也会迎来陌路') >= 0; }), false);
    var ch6Tags = $$('#cmTags .cm-tag').map(function(t){ return t.textContent.trim(); });
    chk('ch6标签总数25', ch6Tags.length, 25);
    chk('ch6含设定机制讨论标签', ch6Tags.some(function(t){ return t.indexOf('设定机制讨论') >= 0; }), true);
    chk('ch6含神话宗教考据短名标签', ch6Tags.some(function(t){ return t.indexOf('神话宗教考据') >= 0; }), true);
    chk('ch6含推演伏笔短名标签', ch6Tags.some(function(t){ return t.indexOf('推演伏笔/猜身世') >= 0; }), true);
    chk('ch6含感动泪目短名标签', ch6Tags.some(function(t){ return t.indexOf('感动/泪目') >= 0; }), true);
    // ch6 标签筛选：选"感动/泪目"后聚合视图收窄
    var ch6TagEl = $$('#cmTags .cm-tag').filter(function(t){ return t.textContent.indexOf('感动/泪目') >= 0; })[0];
    if(ch6TagEl){
      ch6TagEl.click();
      await wait(200);
      chk('ch6标签筛选生效', $$('.cm-full-module').length < 134, true);
      $('#cmTags .cm-tag').click();   // "全部"还原
      await wait(200);
      chk('ch6标签筛选还原', $$('.cm-full-module').length, 134);
    }
    // 切回第1章：恢复
    $('.lp-item[data-cid="ch1"]').click();
    await wait(600);
    chk('ch6切回后标题恢复', $('#chapTitle').textContent, '第1章 面试');
    chk('ch6切回后总条数恢复', $('#cmCount').textContent, '6830条');
    chk('ch6切回后目录高亮恢复', $('.lp-item.active').getAttribute('data-cid'), 'ch1');
  }

  // === 评论名词知识卡片（comment-glossary/v1）===
  // 前置：当前在 ch1（上面 ch6 块已切回），默认聚合视图
  chk('glossary 已加载', !!window.__glossaryReady, true);
  chk('glossary 无错误', window.__glossaryError, null);
  chk('glossary 实体数', window.__glossaryStats && window.__glossaryStats.entities, 25);
  chk('glossary 可下划线标注数', window.__glossaryStats && window.__glossaryStats.terms, 111);
  chk('默认视图下划线名词数', $$('.cm-term').length, 29);
  chk('名词全部带 data-entity', $$('.cm-term').every(function(el){ return !!el.getAttribute('data-entity'); }), true);
  chk('名词可键盘聚焦(tabindex=0)', $$('.cm-term').every(function(el){ return el.getAttribute('tabindex') === '0'; }), true);
  chk('名词颜色继承正文', getComputedStyle($('.cm-term')).color, getComputedStyle($('.cm-term').parentNode).color);
  chk('名词为虚线下划线', getComputedStyle($('.cm-term')).textDecorationStyle, 'dotted');
  chk('名词文本未被改动(黑吗喽)', $$('.cm-term').some(function(el){ return el.textContent === '黑吗喽' || el.textContent === '故障乌托邦'; }), true);
  chk('正文无脚注残留', $$('.cm-item .content').some(function(el){ return /\[fn=\d+\]/.test(el.textContent); }), false);
  chk('首屏评论正常渲染(未被 glossary 阻塞)', $$('.cm-item').length, 1505);
  chk('卡片容器唯一', $$('#cmGlossaryCard').length, 1);
  chk('卡片挂在 body 下', $('#cmGlossaryCard').parentNode === document.body, true);
  chk('卡片初始关闭', $('#cmGlossaryCard').getAttribute('data-open'), null);
  chk('卡片 fixed 定位', getComputedStyle($('#cmGlossaryCard')).position, 'fixed');

  // hover：200ms 前不打开，之后打开；内容为纯文本；来源 HTTPS
  var glCard = $('#cmGlossaryCard');
  var glVis = function(){ return $$('.cm-term').filter(function(el){ return el.getBoundingClientRect().height > 0; }); };
  var glInVp = function(){ var r = glCard.getBoundingClientRect(); return r.left >= 0 && r.right <= innerWidth && r.top >= 0 && r.bottom <= innerHeight + 1; };
  var glTerm = glVis().filter(function(el){ return innerHeight - el.getBoundingClientRect().bottom > 360; })[0] || glVis()[0];
  glTerm.dispatchEvent(new MouseEvent('mouseover', {bubbles: true, relatedTarget: glTerm.parentNode}));
  await wait(60);
  chk('hover 60ms 未打开', glCard.getAttribute('data-open'), null);
  await wait(220);
  chk('hover 260ms 已打开', glCard.getAttribute('data-open'), '1');
  chk('卡片名称非空', !!glCard.querySelector('.cm-gl-name') && glCard.querySelector('.cm-gl-name').textContent.length > 0, true);
  chk('卡片有释义', !!glCard.querySelector('.cm-gl-summary') && glCard.querySelector('.cm-gl-summary').textContent.length > 0, true);
  chk('卡片来源链接均为 HTTPS+noopener', $$('#cmGlossaryCard .cm-gl-sources a').length > 0
    && $$('#cmGlossaryCard .cm-gl-sources a').every(function(a){ return a.href.indexOf('https://') === 0 && a.rel.indexOf('noopener') >= 0; }), true);
  // 上方优先(上方空间 >= 120px 或不小于下方)；最大高度 <= 所在一侧可用空间 → 不遮挡名词，超出部分卡片内滚动
  var glRule = function(el){
    var r = glCard.getBoundingClientRect(), t = el.getBoundingClientRect();
    var sB = innerHeight - t.bottom - 16, sA = t.top - 16;
    var expectAbove = sA >= 120 || sA >= sB;
    return {above: r.bottom <= t.top + 1, below: r.top >= t.bottom - 1, expectAbove: expectAbove,
            fits: r.height <= (expectAbove ? sA : sB) + 1, side: glCard.getAttribute('data-side'), h: r.height};
  };
  var glP0 = glRule(glTerm);
  chk('卡片位置规则(上方优先/不足翻转)', glP0.expectAbove ? glP0.above : glP0.below, true);
  chk('卡片不遮挡名词(高度<=该侧空间)', glP0.fits, true);
  chk('卡片高度不超过 420', glP0.h <= 420, true);
  chk('卡片 data-side 与位置一致', glP0.side, glP0.expectAbove ? 'above' : 'below');
  chk('卡片内容区可内部滚动', getComputedStyle(glCard).overflowY, 'auto');
  chk('卡片在视口内', glInVp(), true);
  chk('未点击前无播放器', $$('#cmGlossaryCard iframe').length, 0);
  chk('图片懒加载', $$('#cmGlossaryCard .cm-gl-img').every(function(im){ return im.getAttribute('loading') === 'lazy'; }), true);
  glTerm.dispatchEvent(new MouseEvent('mouseout', {bubbles: true, relatedTarget: glCard}));
  await wait(80);
  chk('鼠标移入卡片保持打开', glCard.getAttribute('data-open'), '1');
  glCard.dispatchEvent(new MouseEvent('mouseleave', {bubbles: false}));
  await wait(60);
  chk('离开 60ms 仍打开', glCard.getAttribute('data-open'), '1');
  await wait(180);
  chk('离开 240ms 已关闭', glCard.getAttribute('data-open'), null);

  // 点击打开 / 再点关闭 / 点外部关闭 / Escape 关闭 / 滚动关闭
  glTerm.click();
  chk('点击打开', glCard.getAttribute('data-open'), '1');
  glTerm.click();
  chk('再点关闭', glCard.getAttribute('data-open'), null);
  glTerm.click(); document.body.click();
  chk('点外部关闭', glCard.getAttribute('data-open'), null);
  glTerm.click();
  document.dispatchEvent(new KeyboardEvent('keydown', {key: 'Escape', bubbles: true}));
  chk('Escape 关闭', glCard.getAttribute('data-open'), null);
  await wait(50);
  glTerm.click();
  chk('Escape 后可再次打开', glCard.getAttribute('data-open'), '1');
  glTerm.click();
  glTerm.click(); var glList = $('#cmList'); glList.scrollTop += 40; await wait(120);
  chk('滚动评论区域关闭', glCard.getAttribute('data-open'), null);

  // 中位：名词距视口顶 200px → 上方可用 184px，卡片在上方且被压到 <= 184px 内部滚动
  var glMid = glVis()[0], glLB = glList.getBoundingClientRect();
  glList.scrollTop += glMid.getBoundingClientRect().top - 200; await wait(120);
  glMid.click(); await wait(60);
  var glPM = glRule(glMid);
  chk('上方 184px 时卡片仍在上方', glPM.above, true);
  chk('上方 184px 时卡片高度被限制在空间内', glPM.fits && glPM.h <= 185, true);
  chk('内容超出时卡片可滚动', glCard.scrollHeight > glCard.clientHeight || glPM.h < 184, true);
  var glSh0 = glCard.scrollTop; glCard.scrollTop = 30; await wait(60);
  chk('卡片内滚动不会关闭卡片', glCard.getAttribute('data-open'), '1');
  glMid.click();
  // 翻转分支：真实布局下列表顶部距视口顶 >120px，永远走上方；用假名词直接驱动定位函数验证「上方 <120px 翻到下方」
  var glFake = document.createElement('div');
  glFake.style.cssText = 'position:fixed;left:240px;top:20px;width:60px;height:18px;';
  document.body.appendChild(glFake);
  glVis()[0].click();                                   // 先打开一张卡（内容就绪）
  window.__glossaryPosition(glCard, glFake); await wait(30);
  var glPF = glRule(glFake);
  chk('贴顶假名词判定为翻转到下方', glPF.expectAbove, false);
  chk('贴顶假名词卡片翻到下方', glPF.side === 'below' && glPF.below, true);
  chk('翻转到下方后不遮挡且在视口内', glPF.fits && glInVp(), true);
  glFake.style.top = '150px'; window.__glossaryPosition(glCard, glFake); await wait(30);   // 上方 134px ≥ 120 → 上方且压到 134px 内
  var glPF2 = glRule(glFake);
  chk('上方 134px 时回到上方且被压缩', glPF2.side === 'above' && glPF2.above && glPF2.fits && glPF2.h <= 135, true);
  glFake.remove();
  document.dispatchEvent(new KeyboardEvent('keydown', {key: 'Escape', bubbles: true}));
  chk('翻转用例后卡片关闭', glCard.getAttribute('data-open'), null);
  // 名词靠底部：上方空间充足 → 保持在上方
  var glLow = glVis().pop();
  glList.scrollTop += (glLow.getBoundingClientRect().bottom - glLB.bottom) + 12; await wait(120);
  glLow.click(); await wait(60);
  chk('靠底部时卡片在上方', glRule(glLow).above, true);
  glLow.click();
  chk('靠底部用例后卡片关闭', glCard.getAttribute('data-open'), null);
  chk('右栏贴右铁律(卡片流程后)', innerWidth - $('.rightrail').getBoundingClientRect().right, 0);

  // 视频：点击播放才建 iframe（可信 HTTPS 播放器、不自动播放），关闭即移除
  var glVideoTerm = glVis().filter(function(el){ return el.getAttribute('data-entity') === 'work-heishenhua'; })[0];
  if(!glVideoTerm){ $$('.sub-toggle').forEach(function(b){ b.click(); }); await wait(200);
    glVideoTerm = glVis().filter(function(el){ return el.getAttribute('data-entity') === 'work-heishenhua'; })[0]; }
  chk('有黑神话名词可见', !!glVideoTerm, true);
  if(glVideoTerm){
    glVideoTerm.click();
    chk('黑神话卡片有播放入口', !!glCard.querySelector('.cm-gl-play'), true);
    chk('点击播放前无 iframe', $$('#cmGlossaryCard iframe').length, 0);
    glCard.querySelector('.cm-gl-play').click();
    var glIfr = glCard.querySelector('iframe');
    chk('点击后创建播放器', !!glIfr, true);
    chk('嵌入地址为 B 站 HTTPS 播放器', !!glIfr && glIfr.src.indexOf('https://player.bilibili.com/player.html') === 0, true);
    chk('禁止自动播放', !!glIfr && !/autoplay=1/.test(glIfr.src), true);
    chk('播放器创建后卡片仍在视口内', glInVp(), true);
    glVideoTerm.click();
    chk('关闭后播放器移除(视频停止)', $$('#cmGlossaryCard iframe').length, 0);
  }

  // 坏数据 / 正文不一致（只读探针 __glossaryNormalize / __glossaryMentionsFor）
  var glN = window.__glossaryNormalize, glM = window.__glossaryMentionsFor;
  chk('坏 schema 被拒绝', glN({schema: 'x'}), null);
  var glG = glN({schema: 'comment-glossary/v1',
    entities: [{id: 'e1', name: '甲', type: 'work', status: 'ready', aliases: ['甲']},
               {id: 'e2', name: '乙', type: 'work', status: 'uncertain', aliases: ['乙']}],
    records: [{comment_id: 'r', text: '甲乙😀甲', status: 'completed', mentions: [
      {start: 0, end: 1, surface: '甲', entity_id: 'e1', status: 'confirmed'},
      {start: 1, end: 2, surface: '乙', entity_id: 'e2', status: 'confirmed'},   // uncertain 卡片 → 丢弃
      {start: 2, end: 3, surface: '甲', entity_id: 'e1', status: 'confirmed'},   // 偏移与正文不符(😀) → 丢弃
      {start: 0, end: 1, surface: '甲', entity_id: 'ghost', status: 'confirmed'}  // 悬空 → 丢弃
    ]}]});
  chk('归一化只保留有效标注', glG.index.r.mentions.length, 1);
  var glKey = {targetId: 144, rowIndex: 11, userGuid: '120481469263', createdAt: '2025/5/18 19:23'};
  chk('正文不一致时跳过标注', glM(Object.assign({}, glKey, {body: '被改过的正文'})), null);
  chk('未知 comment_id 跳过标注', glM({targetId: 99999, rowIndex: 1, userGuid: 'x', createdAt: '', body: '修仙朋克2077'}), null);
  chk('正文一致时使用标注', (glM(Object.assign({}, glKey, {body: '修仙朋克2077'})) || []).length, 1);

  // 标签筛选视图（提及其他作品）：名词更多且可打开
  var glTagLeaf = function(txt){ return $$('#cmTags .cm-tag-label').filter(function(el){ return el.textContent.indexOf(txt) >= 0; })[0]; };
  glTagLeaf('提及其他').click(); await wait(500);
  chk('筛选视图名词数', $$('.cm-term').length, 66);
  var glF = glVis()[0]; glF.click();
  chk('筛选视图可打开卡片', glCard.getAttribute('data-open'), '1');
  glF.click();
  // 官方页：不起大按钮，只在来源列表第一条以「名称（起点中文网）」出现
  var glByEnt = function(id){ return glVis().filter(function(el){ return el.getAttribute('data-entity') === id; })[0]; };
  var glSrcs = function(){ return $$('#cmGlossaryCard .cm-gl-sources li').map(function(li){ var a = li.querySelector('a'); return a.textContent + ' ' + a.href; }); };
  var glQd = glByEnt('work-guzhangwutuobang');
  chk('有故障乌托邦名词', !!glQd, true);
  if(glQd){ glQd.click();
    chk('卡片无大按钮', $$('#cmGlossaryCard .cm-gl-official').length, 0);
    chk('来源第一条是起点中文网', glSrcs()[0], '故障乌托邦（起点中文网） https://book.qidian.com/info/1038465154/');
    var glA0 = $('#cmGlossaryCard .cm-gl-sources a');   // 只断言属性，不在测试里真点外链（无头浏览器会直接导航走）
    chk('起点链接新窗口+noopener', glA0.target === '_blank' && glA0.rel.indexOf('noopener') >= 0, true);
    glQd.click(); }
  var glAu = glByEnt('person-huwei');
  chk('有狐尾的笔名词', !!glAu, true);
  if(glAu){ glAu.click();
    chk('作者卡片来源第一条是起点作者页', glSrcs()[0], '狐尾的笔（起点中文网作者页） https://my.qidian.com/author/402481273/');
    glAu.click(); }
  var glJy = glByEnt('work-jiuyuguaidan');
  if(glJy){ glJy.click();
    chk('来源已有同地址不重复', glSrcs().filter(function(x){ return x.indexOf('book.qidian.com/info/1045191725/') >= 0; }).length, 1);
    glJy.click(); }
  var glNo = glByEnt('work-fabao') || glByEnt('work-cyberpunk2077');
  if(glNo){ glNo.click();
    chk('无官方页的实体不自动加来源', glSrcs().every(function(x){ return x.indexOf('（起点中文网') < 0 && x.indexOf('（官方页面）') < 0; }), true);
    glNo.click(); }
  glTagLeaf('全部').click(); await wait(400);
  chk('还原后名词数', $$('.cm-term').length, 29);

  // 分页后新增评论可打开（最新 tab：跨作品评论较旧，翻 4 页后才出现）
  $('#cmSort .cm-tab[data-sort="latest"]').click(); await wait(400);
  for(var pi = 0; pi < 12 && $$('.cm-term').length === 0; pi++){ $('#cmList').scrollTop = $('#cmList').scrollHeight; await wait(450); }
  var glNew = glVis()[0];
  chk('分页加载后出现名词', !!glNew, true);
  if(glNew){
    glNew.dispatchEvent(new MouseEvent('mouseover', {bubbles: true, relatedTarget: glNew.parentNode})); await wait(260);
    chk('分页新增名词 hover 打开', glCard.getAttribute('data-open'), '1');
    glNew.click();
  }
  $('#cmSort .cm-tab[data-sort="default"]').click(); await wait(300);
  chk('切回默认名词数', $$('.cm-term').length, 29);

  // 单对象视图：段 131（黑吗喽评论集中）全部一级评论里名词可打开
  $('.para-bubble[data-idx="131"]').click(); await wait(400);
  chk('单对象视图有名词', glVis().length > 0, true);
  var glS = glVis()[0]; glS.click();
  chk('单对象视图可打开卡片', glCard.getAttribute('data-open'), '1');
  glS.click();
  chk('单对象视图右栏贴右', innerWidth - $('.rightrail').getBoundingClientRect().right, 0);
  $('.cm-quote-back').click(); await wait(400);
  chk('返回后名词数', $$('.cm-term').length, 29);

  // 切章：打开卡片并播放视频 → 切到 ch2 关闭并移除播放器；切回 ch1 从缓存复用
  var glVT = glVis().filter(function(el){ return el.getAttribute('data-entity') === 'work-heishenhua'; })[0];
  if(!glVT){ $$('.sub-toggle').forEach(function(b){ b.click(); }); await wait(200);
    glVT = glVis().filter(function(el){ return el.getAttribute('data-entity') === 'work-heishenhua'; })[0]; }
  if(glVT){ glVT.click(); if(glCard.querySelector('.cm-gl-play')) glCard.querySelector('.cm-gl-play').click(); }
  $('.lp-item[data-cid="ch2"]').click(); await wait(1800);
  chk('切章后卡片关闭', glCard.getAttribute('data-open'), null);
  chk('切章后播放器移除', $$('#cmGlossaryCard iframe').length, 0);
  chk('ch2 评论正常', $$('.cm-item').length, 858);
  $('.lp-item[data-cid="ch1"]').click(); await wait(1500);
  chk('切回 ch1 名词从缓存复用', $$('.cm-term').length, 29);
  chk('切回后 glossary 无错误', window.__glossaryError, null);
  chk('切回后右栏贴右', innerWidth - $('.rightrail').getBoundingClientRect().right, 0);

  return out.join('\n');
})()
JSEOF
)

RESULT=$($BROWSER eval "$JS" 2>&1 | tail -n +1)

# agent-browser 可能把结果包在一层引号里，去掉首尾引号与转义
RESULT=$(printf '%s' "$RESULT" | sed -e 's/^"//' -e 's/"$//' -e 's/\\n/\n/g' -e 's/\\"/"/g')

# ---------- B2. ch2~ch6 名词卡片数据（2026-12-04）----------
# 单独一次 eval：一次 eval 跑太久（>40s）agent-browser 守护进程会不稳定，所以不并入上面的 B 段。
JS2=$(cat <<'JSEOF'
(async function(){
  var out = [];
  function chk(name, actual, expected){
    out.push((String(actual)===String(expected)?'PASS':'FAIL')+'|'+name+'|'+actual+'|'+expected);
  }
  var $  = function(s){ return document.querySelector(s); };
  var $$ = function(s){ return Array.prototype.slice.call(document.querySelectorAll(s)); };
  var wait = function(ms){ return new Promise(function(r){ setTimeout(r, ms); }); };
  var glCard = $('#cmGlossaryCard');
  var glTagLeaf = function(txt){ return $$('#cmTags .cm-tag-label').filter(function(el){ return el.textContent.indexOf(txt) >= 0; })[0]; };
  // 每章加载自己的 glossary（记录数不同），切章无残留错误；点「其他」类标签后出现名词，名词可打开卡片
  var glExp = {ch2: 36, ch3: 15, ch4: 71, ch5: 160, ch6: 35};
  var glCids = ['ch2', 'ch3', 'ch4', 'ch5', 'ch6'];
  for(var gi = 0; gi < glCids.length; gi++){
    var gc = glCids[gi];
    $('.lp-item[data-cid="' + gc + '"]').click(); await wait(1800);
    chk(gc + ' glossary 记录数', window.__glossaryStats && window.__glossaryStats.records, glExp[gc]);
    chk(gc + ' glossary 无错误', window.__glossaryError, null);
    var glLeaf = $$('#cmTags .cm-tag-label').filter(function(el){ return /其他/.test(el.textContent); })[0];
    chk(gc + ' 有跨作品标签', !!glLeaf, true);
    if(glLeaf){ glLeaf.click(); await wait(500); }
    chk(gc + ' 筛选视图有名词', $$('.cm-term').length > 0, true);
    var glAny = $$('.cm-term')[0];
    if(glAny){ glAny.click(); await wait(60);
      chk(gc + ' 名词可打开卡片', glCard.getAttribute('data-open'), '1');
      chk(gc + ' 卡片有名称与释义', !!glCard.querySelector('.cm-gl-name') && !!glCard.querySelector('.cm-gl-summary'), true);
      glAny.click(); await wait(60); }
    var allLeaf = glTagLeaf('全部');
    if(allLeaf){ allLeaf.click(); await wait(400); }
    chk(gc + ' 切章后卡片关闭', glCard.getAttribute('data-open'), null);
  }
  $('.lp-item[data-cid="ch1"]').click(); await wait(1500);
  chk('B2 切回 ch1 名词数', $$('.cm-term').length, 29);
  chk('B2 切回后 glossary 无错误', window.__glossaryError, null);
  return out.join('\n');
})()
JSEOF
)
RESULT_B2=$($BROWSER eval "$JS2" 2>&1 | tail -n +1)
RESULT_B2=$(printf '%s' "$RESULT_B2" | sed -e 's/^"//' -e 's/"$//' -e 's/\\n/\n/g' -e 's/\\"/"/g')
# 与 B 段结果拼接（C 段结果随后追加）
RESULT="${RESULT}"$'\n'"${RESULT_B2}"

# ---------- C. glossary 静默降级（404）：复制站点到临时目录，把 glossaryUrl 指向不存在的文件 ----------
PORT2=$((PORT+1))
TMPD=$(mktemp -d)
cp "$DIR/index.html" "$DIR"/comment-data*.json "$TMPD/"
cp -R "$DIR/avatars" "$DIR/fonts" "$DIR/icons" "$TMPD/" 2>/dev/null
python3 - "$TMPD/index.html" <<'PY404'
import pathlib, sys
p = pathlib.Path(sys.argv[1]); s = p.read_text(encoding="utf-8")
p.write_text(s.replace("glossaryUrl: 'comment-glossary.json'", "glossaryUrl: 'comment-glossary-missing.json'"), encoding="utf-8")
PY404
grep -q "comment-glossary-missing.json" "$TMPD/index.html" || { echo "FAIL: 临时副本未改到 glossaryUrl"; rm -rf "$TMPD"; exit 1; }
python3 -m http.server "$PORT2" --directory "$TMPD" >/dev/null 2>&1 &
SERVER_PID2=$!
trap 'kill $SERVER_PID 2>/dev/null; wait $SERVER_PID 2>/dev/null; kill $SERVER_PID2 2>/dev/null; $BROWSER close >/dev/null 2>&1; rm -rf "$TMPD"' EXIT
sleep 1.5
$BROWSER open "http://127.0.0.1:${PORT2}/index.html" >/dev/null 2>&1
sleep 4
RESULT2=$($BROWSER eval "(function(){ var o=[]; function c(n,a,e){ o.push((String(a)===String(e)?'PASS':'FAIL')+'|'+n+'|'+a+'|'+e); }
  c('glossary404错误标记', window.__glossaryError, 'HTTP 404');
  c('glossary404不阻塞评论', document.querySelectorAll('.cm-item').length, 1505);
  c('glossary404无名词', document.querySelectorAll('.cm-term').length, 0);
  c('glossary404无卡片内容', document.getElementById('cmGlossaryCard').getAttribute('data-open'), null);
  return o.join('\n'); })()" 2>&1)
RESULT2=$(printf '%s' "$RESULT2" | sed -e 's/^"//' -e 's/"$//' -e 's/\\n/\n/g')
RESULT="$RESULT
$RESULT2"
kill $SERVER_PID2 2>/dev/null; wait $SERVER_PID2 2>/dev/null; rm -rf "$TMPD"

# ---------- 输出结果 ----------
PASS=0; FAIL=0
echo "──────── 章节评论页冒烟测试（PRD §16）────────"
while IFS='|' read -r status name actual expected; do
  [ -z "${status:-}" ] && continue
  case "$status" in
    PASS) printf '  ✓ %-28s %s\n' "$name" "$actual"; PASS=$((PASS+1));;
    FAIL) printf '  ✗ %-28s 实际=%s 期望=%s\n' "$name" "$actual" "$expected"; FAIL=$((FAIL+1));;
  esac
done <<< "$RESULT"
# 守卫：eval 抛错 / 超时 / 被杀时 RESULT 不含任何断言行，不能当「0 失败」放过
if [ "$PASS" -eq 0 ]; then
  echo "✗ B 段未产生任何断言结果（eval 报错或超时），原始输出如下："
  printf '%s\n' "$RESULT" | head -c 2000
  echo
  exit 1
fi
if [ "$PASS" -lt 500 ]; then
  echo "✗ B 段断言数异常偏少（$PASS 项，预期 500+），eval 可能中途抛错，原始输出末尾如下："
  printf '%s\n' "$RESULT" | tail -c 600
  echo
  exit 1
fi
echo "─────────────────────────────────────────────"
echo "  通过 $PASS 项，失败 $FAIL 项"
[ "$FAIL" -eq 0 ] || exit 1
