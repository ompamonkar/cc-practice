#!/bin/bash
# multi-news.sh
# HN / Reddit / Lobsters のトップ記事を取得し、統合ランキングで Claude にサマリーさせる
#
# 使い方:
#   bash multi-news.sh                          # 全ソース、Markdown で出力
#   bash multi-news.sh --source hn,reddit       # HN と Reddit のみ
#   bash multi-news.sh --format json            # JSON 形式で出力

set -euo pipefail

# ---- デフォルト値 ----
SOURCES="hn,reddit,lobsters"
FORMAT="markdown"

# ---- 引数パース ----
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      cat <<'EOF'
使い方:
  bash multi-news.sh [オプション] [> 出力ファイル]

説明:
  Hacker News・Reddit・Lobsters からトップ記事を取得し、
  正規化スコアで統合ランキングを作成して Claude でサマリーします。

オプション:
  -h, --help                         このヘルプを表示して終了
  --source <hn,reddit,lobsters>      取得するソースをカンマ区切りで指定（デフォルト: 全ソース）
  --format <markdown|html|json>      出力形式（デフォルト: markdown）

使用例:
  bash multi-news.sh                              # 全ソース、Markdown
  bash multi-news.sh --source hn,reddit           # HN + Reddit のみ
  bash multi-news.sh --format json > out.json     # JSON で保存
  bash multi-news.sh --source lobsters --format html > out.html

依存:
  - curl, jq    (API 取得・JSON 処理)
  - claude CLI  (サマリー生成)
EOF
      exit 0
      ;;
    --source)
      shift
      SOURCES="${1:-}"
      if [[ -z "$SOURCES" ]]; then
        echo "エラー: --source にソース名を指定してください（例: hn,reddit,lobsters）" >&2
        exit 1
      fi
      IFS=',' read -ra _chk <<< "$SOURCES"
      for _s in "${_chk[@]}"; do
        _s="${_s// /}"
        if [[ "$_s" != "hn" && "$_s" != "reddit" && "$_s" != "lobsters" ]]; then
          echo "エラー: 不明なソース「${_s}」。hn / reddit / lobsters のいずれかを指定してください" >&2
          exit 1
        fi
      done
      ;;
    --format)
      shift
      FORMAT="${1:-}"
      if [[ "$FORMAT" != "markdown" && "$FORMAT" != "html" && "$FORMAT" != "json" ]]; then
        echo "エラー: --format には markdown / html / json のいずれかを指定してください" >&2
        exit 1
      fi
      ;;
    *)
      echo "不明なオプション: $1" >&2
      exit 1
      ;;
  esac
  shift
done

TODAY="$(date '+%Y-%m-%d')"

# ---- HTTP ヘルパー (指数バックオフ付きリトライ) ----
_curl_get() {
  local url="$1"
  local ua="${2:-multi-news/1.0}"
  local attempt=1
  local delay=2
  local response http_code body

  while [[ $attempt -le 3 ]]; do
    response=$(curl -s -w "\n%{http_code}" --max-time 15 \
      -H "User-Agent: ${ua}" "$url")
    http_code=$(echo "$response" | tail -1)
    body=$(echo "$response" | head -n -1)

    if [[ "$http_code" -eq 200 && -n "$body" && "$body" != "null" ]]; then
      echo "$body"
      return 0
    fi

    if [[ "$http_code" -eq 429 ]]; then
      echo "  レート制限 (attempt ${attempt}/3)、${delay}s 待機..." >&2
    elif [[ "$http_code" -eq 000 ]]; then
      echo "  ネットワークエラー (attempt ${attempt}/3)、${delay}s 待機..." >&2
    else
      echo "  HTTP ${http_code} (attempt ${attempt}/3)、${delay}s 待機..." >&2
    fi

    sleep $delay
    delay=$((delay * 2))
    attempt=$((attempt + 1))
  done

  echo "取得失敗: $url" >&2
  return 1
}

# ---- フェッチ関数 (共通スキーマ: {source, title, url, score, comments}) ----

fetch_hn() {
  echo "▶ Hacker News を取得中..." >&2
  local top_ids
  top_ids=$(_curl_get "https://hacker-news.firebaseio.com/v0/topstories.json") || return 1

  echo "$top_ids" | jq '.[0:10][]' | while read -r id; do
    sleep 1
    _curl_get "https://hacker-news.firebaseio.com/v0/item/${id}.json" || exit 1
  done | jq -s '[.[] | {
    source: "HackerNews",
    title,
    url: (.url // ("https://news.ycombinator.com/item?id=" + (.id | tostring))),
    score:    (.score       // 0),
    comments: (.descendants // 0)
  }]'
}

fetch_reddit() {
  echo "▶ Reddit (r/programming) を取得中..." >&2
  _curl_get \
    "https://www.reddit.com/r/programming/top.json?limit=10&t=day" \
    "multi-news-aggregator/1.0" \
  | jq '[.data.children[].data | {
      source:   "Reddit",
      title,
      url,
      score,
      comments: .num_comments
    }]'
}

fetch_lobsters() {
  echo "▶ Lobsters を取得中..." >&2
  _curl_get "https://lobste.rs/hottest.json" \
  | jq '[.[0:10][] | {
      source:   "Lobsters",
      title,
      url,
      score,
      comments: .comment_count
    }]'
}

# ---- スコア正規化 (ソース内 min-max → 0〜100) ----
normalize_scores() {
  jq '
    if length == 0 then [] else
      (map(.score) | max) as $max |
      (map(.score) | min) as $min |
      map(. + {
        normalized_score: (
          if $max == $min then 50
          elif $max == 0   then 0
          else ((.score - $min) / ($max - $min) * 100) | round
          end
        )
      })
    end
  '
}

# ---- 各ソースからデータ収集 → 統合 ----
COMBINED="[]"
IFS=',' read -ra SOURCE_LIST <<< "$SOURCES"

for src in "${SOURCE_LIST[@]}"; do
  src="${src// /}"
  data=$(fetch_"${src}")
  normalized=$(echo "$data" | normalize_scores)
  COMBINED=$(jq -n --argjson a "$COMBINED" --argjson b "$normalized" '$a + $b')
done

# 正規化スコア降順でソートし、上位10件を取得
TOP_JSON=$(echo "$COMBINED" | jq 'sort_by(-.normalized_score) | .[0:10]')
COUNT=$(echo "$TOP_JSON" | jq 'length')

if [[ "$COUNT" -eq 0 ]]; then
  echo "取得できた記事が0件でした。" >&2
  exit 0
fi

echo "▶ Claude で統合サマリー生成中（${COUNT}件）..." >&2

# ---- ヘッダー用ソースラベル ----
SOURCES_LABEL="${SOURCES//,/ \/ }"
TITLE="ニュース統合サマリー — ${TODAY} (${SOURCES_LABEL})"

# ---- フォーマット別プロンプト要件 ----
case "$FORMAT" in
  html)
    FORMAT_REQUIREMENTS="- 完全な HTML ドキュメントとして出力する（<html><head><body> を含む。<head> に <meta charset=\"UTF-8\"> と <title> を入れる）
- コードブロック（\`\`\`）で囲まず HTML をそのまま出力する
- <h1> タグに「${TITLE}」を入れる
- 各記事を <ol><li> で列挙する
- 出典（source）を <span class=\"source\"> でバッジ風に表示する
- タイトルは <a href=\"URL\"> でリンクにする
- 正規化スコアと元スコア・コメント数を小さく表示する
- 各記事の日本語説明を <p> タグで記述する
- まとめを <h2>トレンドまとめ</h2> + <p> で出力する"
    CLAUDE_INSTRUCTION="上記の指示に従って HTML を出力してください。余計な前置きは不要です。"
    ;;
  json)
    FORMAT_REQUIREMENTS="- JSON オブジェクトのみを出力する（コードブロック記号・説明文は不要）
- スキーマ:
  {
    \"date\": \"${TODAY}\",
    \"sources\": [\"hn\", \"reddit\", \"lobsters\"],
    \"title\": \"${TITLE}\",
    \"articles\": [
      {
        \"rank\": 1,
        \"source\": \"...\",
        \"title\": \"...\",
        \"url\": \"...\",
        \"score\": N,
        \"normalized_score\": N,
        \"comments\": N,
        \"summary\": \"日本語の説明\"
      }
    ],
    \"trend\": \"全体トレンドの日本語説明（2〜3文）\"
  }"
    CLAUDE_INSTRUCTION="上記の指示に従って JSON のみを出力してください。コードブロックや説明文は不要です。"
    ;;
  *)  # markdown
    FORMAT_REQUIREMENTS="- 最初のヘッダーを「# ${TITLE}」にする
- 各記事を番号付きリストで列挙する
- 各記事に: 出典（source）、タイトル（英語）、URL リンク、正規化スコア（元スコア）、コメント数を含める
- 各記事の下に、内容を推測した 1〜2 文の日本語説明を書く
- 最後に全体のトレンドを 2〜3 文で「## トレンドまとめ」としてまとめる"
    CLAUDE_INSTRUCTION="上記の指示に従って Markdown を出力してください。余計な前置きは不要です。"
    ;;
esac

PROMPT="以下は ${SOURCES_LABEL} から取得し、各ソース内でスコアを正規化（0〜100）した上で統合ランキングした記事の JSON データです。
これを統合サマリーとして出力してください。

## フォーマット要件
${FORMAT_REQUIREMENTS}

## データ
${TOP_JSON}"

echo "${PROMPT}" | claude -p "${CLAUDE_INSTRUCTION}"
