# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this project does

A set of Bash scripts that fetch the Hacker News top 10 stories and process them in different ways:

- **`hn-top10.sh`** — Fetches top 10 HN story IDs from the Firebase API and returns them as a JSON array of `{id, title, url}` objects.
- **`hn-summary.sh`** — Calls `hn-top10.sh`, then pipes the JSON into `claude -p` to generate a Japanese-language Markdown summary with trend analysis.

## Running the scripts

```bash
# Fetch raw top-10 JSON
bash hn-top10.sh

# Generate a Japanese Markdown summary via Claude (requires `claude` CLI)
bash hn-summary.sh
bash hn-summary.sh > summary.md

```

## Dependencies

- `curl`, `jq` — for HN API calls and JSON processing
- `claude` CLI — required only by `hn-summary.sh` (pipes prompt via `claude -p`)

## Architecture notes

- `hn-summary.sh` sources `hn-top10.sh` as a subprocess and passes its JSON output as a prompt to `claude -p` via stdin.
- All scripts use `set -euo pipefail` for strict error handling.

## セッション振り返り（2026-04-03）

### うまくいった指示のパターン

- **明確な削除指示**：「〇〇への参照をすべて削除して」のように対象と範囲を明示した指示は、確認不要で一発で実行できた。
- **目的語を具体的に**：ファイル名・スクリプト名を明示することで、曖昧さなく作業できた。

### 手戻りが発生した場面とその原因

- 今セッションでは明確な手戻りは発生しなかった。
- ただし `hn-translate.sh` の削除時、ファイル自体は存在しなかったにもかかわらず、存在確認（Glob）→ CLAUDE.md の複数箇所を個別に4回編集する流れになった。事前に参照箇所を一括で把握してから編集すれば、よりスムーズだった。

### 次回のセッションで気をつけること

- 削除・変更前にファイルの全体像を把握してから編集に入る（Read → まとめて編集）。
- 指示が「〇〇を消して」だけでなく「なぜ不要か」も添えてもらえると、関連する記述（アーキテクチャ説明・依存関係など）の取捨選択がより正確になる。
- CLAUDE.md やメモリへの反映タイミングは、セッション終盤にまとめて行うより、判断が確定した時点で即時反映する方が漏れが少ない。
