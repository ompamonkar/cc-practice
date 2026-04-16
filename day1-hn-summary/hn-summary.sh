#!/bin/bash
# hn-summary.sh
# HN トップ10 を取得し、Claude Code でサマリーして Markdown を出力する
#
# 使い方:
#   bash hn-summary.sh            # 標準出力に Markdown を出力
#   bash hn-summary.sh > out.md   # ファイルに保存

set -euo pipefail

CATEGORIZE=""
MIN_COMMENTS=""
FORMAT="markdown"

while [[ $# -gt 0 ]]; do
  case "${1}" in
    -h|--help)
      cat <<'EOF'
使い方:
  bash hn-summary.sh [オプション] [> 出力ファイル]

説明:
  Hacker News のトップ10記事を取得し、Claude を使って
  日本語の Markdown サマリーを生成します。

オプション:
  -h, --help                        このヘルプを表示して終了
  --categorize <カテゴリ>             指定カテゴリに合致する記事だけを抽出してサマリーする
  --min-comments <N>                コメント数が N 件以上の記事だけを対象にする
  --format <markdown|html|json>     出力形式を指定する（デフォルト: markdown）

使用例:
  bash hn-summary.sh                                        # 全記事を Markdown でサマリー
  bash hn-summary.sh --format html > summary.html          # HTML で出力
  bash hn-summary.sh --format json > summary.json          # JSON で出力
  bash hn-summary.sh --categorize "AI" --format json       # AI記事を JSON で
  bash hn-summary.sh --min-comments 100 --format html      # 100コメント以上を HTML で

依存:
  - curl, jq    (HN API の取得・JSON 処理)
  - claude CLI  (サマリー生成)
EOF
      exit 0
      ;;
    --categorize)
      shift
      CATEGORIZE="${1:-}"
      if [[ -z "$CATEGORIZE" ]]; then
        echo "エラー: --categorize にカテゴリ名を指定してください" >&2
        exit 1
      fi
      ;;
    --min-comments)
      shift
      MIN_COMMENTS="${1:-}"
      if [[ -z "$MIN_COMMENTS" || ! "$MIN_COMMENTS" =~ ^[0-9]+$ ]]; then
        echo "エラー: --min-comments には正の整数を指定してください" >&2
        exit 1
      fi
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

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TODAY="$(date '+%Y-%m-%d')"

echo "▶ HN トップ10 を取得中..." >&2
STORIES_JSON="$(bash "${SCRIPT_DIR}/hn-top10.sh")"

if [[ -n "$MIN_COMMENTS" ]]; then
  STORIES_JSON="$(echo "$STORIES_JSON" | jq --argjson min "$MIN_COMMENTS" '[.[] | select(.comments >= $min)]')"
  COUNT="$(echo "$STORIES_JSON" | jq 'length')"
  echo "▶ ${MIN_COMMENTS} コメント以上の記事: ${COUNT} 件" >&2
  if [[ "$COUNT" -eq 0 ]]; then
    echo "該当する記事がありませんでした（--min-comments ${MIN_COMMENTS}）。" >&2
    exit 0
  fi
fi

echo "▶ Claude でサマリー生成中..." >&2

HEADER_SUFFIX=""
[[ -n "$CATEGORIZE" ]] && HEADER_SUFFIX="${HEADER_SUFFIX} (カテゴリ: ${CATEGORIZE})"
[[ -n "$MIN_COMMENTS" ]] && HEADER_SUFFIX="${HEADER_SUFFIX} (${MIN_COMMENTS}コメント以上)"
TITLE="Hacker News トップ10 サマリー — ${TODAY}${HEADER_SUFFIX}"

# Build format-specific output requirements
case "$FORMAT" in
  html)
    FORMAT_REQUIREMENTS="- 完全な HTML ドキュメントとして出力する（<html><head><body> を含む。<head> に <meta charset=\"UTF-8\"> と <title> を入れる）
- コードブロック（\`\`\`）で囲まず、HTML をそのまま出力する
- <h1> タグに「${TITLE}」を入れる
- 各記事を <ol><li> で列挙し、タイトルは <a href=\"URL\"> でリンクにする
- 各記事の日本語説明を <p> タグで記述する
- まとめ・トレンドセクションを <h2> + <p> で出力する"
    CLAUDE_INSTRUCTION="上記の指示に従って HTML を出力してください。余計な前置きは不要です。"
    ;;
  json)
    FORMAT_REQUIREMENTS="- JSON オブジェクトのみを出力する（コードブロック記号や説明文は不要）
- スキーマ:
  {
    \"date\": \"${TODAY}\",
    \"title\": \"${TITLE}\",
    \"articles\": [
      { \"rank\": 1, \"title\": \"...\", \"url\": \"...\", \"comments\": N, \"summary\": \"日本語の説明\" }
    ],
    \"trend\": \"全体トレンドの日本語説明（1〜2文）\"
  }"
    CLAUDE_INSTRUCTION="上記の指示に従って JSON のみを出力してください。コードブロックや説明文は不要です。"
    ;;
  *)  # markdown
    FORMAT_REQUIREMENTS="- 最初のヘッダーを「# ${TITLE}」にする
- 各記事を番号付きリストで列挙する
- 各記事に: タイトル（英語）、URL リンク、コメント数を含める
- 各記事の下に、内容を推測した 1〜2 文の日本語説明を書く
- 最後に全体のトレンドを 2〜3 文で「## トレンドまとめ」としてまとめる"
    CLAUDE_INSTRUCTION="上記の指示に従って Markdown を出力してください。余計な前置きは不要です。"
    ;;
esac

if [[ -n "$CATEGORIZE" ]]; then
  PROMPT="以下は Hacker News のトップ10記事の JSON データです。
この中から「${CATEGORIZE}」カテゴリに関連する記事だけを抽出してサマリーしてください。

## フォーマット要件
${FORMAT_REQUIREMENTS}
- 「${CATEGORIZE}」に関連すると判断した記事のみを対象にする
- 各記事の下に、内容を推測した 1〜2 文の日本語説明を書く
- 該当記事がない場合はその旨を出力する
- 最後に該当記事のまとめを 1〜2 文で出力する

## データ
${STORIES_JSON}"
else
  PROMPT="以下は Hacker News のトップ10記事の JSON データです。
これをサマリーしてください。

## フォーマット要件
${FORMAT_REQUIREMENTS}

## データ
${STORIES_JSON}"
fi

echo "${PROMPT}" | claude -p "${CLAUDE_INSTRUCTION}"
