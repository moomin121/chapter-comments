#!/usr/bin/env bash
# publish.sh —— 一键发布到 GitHub Pages
#
# 用法：
#   ./publish.sh                # 自动 commit（缺省消息）+ push + 验证线上
#   ./publish.sh "fix: xxx"     # 指定 commit 消息
#
# 流程：
#   1. git add -A（.workbuddy/ 等由 .gitignore 排除）
#   2. 若有改动 → commit（pre-commit 钩子自动跑 271 项冒烟测试，失败即中止，不会发布）
#   3. push origin master
#   4. 轮询 GitHub Pages 构建状态至 built（通常 1-2 分钟）
#   5. curl 验证线上 200，且页面入口和评论数据文件已部署
#
# 线上：https://moomin121.github.io/chapter-comments/
# 仓库：https://github.com/moomin121/chapter-comments
set -euo pipefail

REPO="moomin121/chapter-comments"
URL="https://moomin121.github.io/chapter-comments/"
BRANCH="master"

cd "$(git rev-parse --show-toplevel)"

echo "── 1/4 检查改动 ──"
git add -A
if git diff --cached --quiet; then
  echo "工作区无改动。"
else
  MSG="${1:-deploy: 发布更新 $(date +%F)}"
  echo "── 2/4 提交（pre-commit 钩子自动跑冒烟测试）──"
  git -c commit.gpgsign=false commit -m "$MSG"
fi

# 本地是否领先远程（有未推送的 commit）
UNPUSHED=$(git rev-list --count origin/${BRANCH}..HEAD 2>/dev/null || echo 1)
if [ "${UNPUSHED}" -eq 0 ]; then
  echo "── 本地与远程一致，无需推送 ──"
else
  echo "── 3/4 推送 origin ${BRANCH} ──"
  git -c commit.gpgsign=false push origin "${BRANCH}"
fi

echo "── 4/4 等待 Pages 构建并验证 ──"
# 等待最新一次构建：commit 对应当前 HEAD 且状态为 built
HEAD_SHA=$(git rev-parse HEAD)

echo -n "  构建: "
for i in $(seq 1 30); do
  LATEST=$(gh api "repos/${REPO}/pages/builds/latest" 2>/dev/null) || LATEST='{}'
  BUILD_SHA=$(echo "${LATEST}" | jq -r '.commit // ""')
  STATUS=$(echo "${LATEST}" | jq -r '.status // ""')
  if [ "${BUILD_SHA}" = "${HEAD_SHA}" ] && [ "${STATUS}" = "built" ]; then
    echo "built ✓"
    break
  fi
  if [ "$i" -eq 30 ]; then
    echo "超时（最后状态: ${STATUS:-未知}, commit: ${BUILD_SHA:-未知}）。可稍后手动访问 ${URL} 确认。"
    exit 1
  fi
  echo -n "."
  sleep 10
done

HTTP=$(curl -s -o /dev/null -w '%{http_code}' "${URL}")
echo "  线上 HTTP ${HTTP}"
[ "${HTTP}" = "200" ] || { echo "✗ 线上不可达"; exit 1; }

# 主校验：线上 Content-Length 与本地 index.html / comment-data.json 字节数一致
LOCAL_SIZE=$(wc -c < index.html | tr -d ' ')
REMOTE_SIZE=$(curl -sIL "${URL}" | tr -d '\r' | awk 'tolower($1)=="content-length:"{s=$2} END{print s}')
if [ "${REMOTE_SIZE}" = "${LOCAL_SIZE}" ]; then
  echo "  index.html 体积 ${REMOTE_SIZE} 字节 = 本地 ✓"
else
  echo "✗ 线上 index.html 体积 ${REMOTE_SIZE:-未知} 与本地 ${LOCAL_SIZE} 不一致（可能 CDN 未刷新，稍后重试）"
  exit 1
fi

LOCAL_DATA_SIZE=$(wc -c < comment-data.json | tr -d ' ')
REMOTE_DATA_SIZE=$(curl -sIL "${URL}comment-data.json" | tr -d '\r' | awk 'tolower($1)=="content-length:"{s=$2} END{print s}')
if [ "${REMOTE_DATA_SIZE}" = "${LOCAL_DATA_SIZE}" ]; then
  echo "  comment-data.json 体积 ${REMOTE_DATA_SIZE} 字节 = 本地 ✓"
else
  echo "✗ 线上 comment-data.json 体积 ${REMOTE_DATA_SIZE:-未知} 与本地 ${LOCAL_DATA_SIZE} 不一致（可能 CDN 未刷新，稍后重试）"
  exit 1
fi

# 附加校验（尽力而为）：下载全文确认轻量数据块与外部评论文件；网络受限时降级为提示
VERIFY_TMP=$(mktemp /tmp/publish_verify.XXXXXX)
if curl -sL --compressed --max-time 60 "${URL}" -o "${VERIFY_TMP}"; then
  if grep -q "GENERATED_COMMENT_DATA_START" "${VERIFY_TMP}"; then
    echo "  页面元数据块已部署 ✓"
  else
    echo "✗ 页面可达但未检测到页面元数据块标记"
    rm -f "${VERIFY_TMP}"
    exit 1
  fi
else
  echo "  （全文校验因网络受限跳过，体积校验已通过）"
fi
rm -f "${VERIFY_TMP}"

VERIFY_DATA_TMP=$(mktemp /tmp/publish_data_verify.XXXXXX)
if curl -sL --compressed --max-time 60 "${URL}comment-data.json" -o "${VERIFY_DATA_TMP}"; then
  if grep -q '"comments":' "${VERIFY_DATA_TMP}"; then
    echo "  评论数据文件已部署 ✓"
  else
    echo "✗ comment-data.json 可达但未检测到 comments 数据"
    rm -f "${VERIFY_DATA_TMP}"
    exit 1
  fi
else
  echo "  （评论数据全文校验因网络受限跳过，体积校验已通过）"
fi
rm -f "${VERIFY_DATA_TMP}"

# 名词卡片数据（comment-glossary/v1）：六章逐个校验，体积一致 + schema 标记
GL_FILES="comment-glossary.json comment-glossary-ch2.json comment-glossary-ch3.json comment-glossary-ch4.json comment-glossary-ch5.json comment-glossary-ch6.json"
for GL_FILE in ${GL_FILES}; do
  LOCAL_GL_SIZE=$(wc -c < "${GL_FILE}" | tr -d ' ')
  REMOTE_GL_SIZE=$(curl -sIL "${URL}${GL_FILE}" | tr -d '\r' | awk 'tolower($1)=="content-length:"{s=$2} END{print s}')
  if [ "${REMOTE_GL_SIZE}" = "${LOCAL_GL_SIZE}" ]; then
    echo "  ${GL_FILE} 体积 ${REMOTE_GL_SIZE} 字节 = 本地 ✓"
  else
    echo "✗ 线上 ${GL_FILE} 体积 ${REMOTE_GL_SIZE:-未知} 与本地 ${LOCAL_GL_SIZE} 不一致（可能 CDN 未刷新，稍后重试）"
    exit 1
  fi
  VERIFY_GL_TMP=$(mktemp /tmp/publish_gl_verify.XXXXXX)
  if curl -sL --compressed --retry 3 --max-time 60 "${URL}${GL_FILE}" -o "${VERIFY_GL_TMP}"; then
    if grep -q '"comment-glossary/v1"' "${VERIFY_GL_TMP}"; then
      echo "  ${GL_FILE} schema comment-glossary/v1 已部署 ✓"
    else
      echo "✗ ${GL_FILE} 可达但未检测到 comment-glossary/v1 schema"
      rm -f "${VERIFY_GL_TMP}"
      exit 1
    fi
  else
    echo "  （${GL_FILE} 全文校验因网络受限跳过，体积校验已通过）"
  fi
  rm -f "${VERIFY_GL_TMP}"
done

echo ""
echo "✅ 发布完成：${URL}"
