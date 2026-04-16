#!/bin/bash
# test.sh — Tests for hn-top10.sh and hn-summary.sh

set -euo pipefail

PASS=0
FAIL=0
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

pass() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

assert_exit_ok() {
  local label="$1"; shift
  if "$@" > /dev/null 2>&1; then
    pass "$label"
  else
    fail "$label (exited $?)"
  fi
}

assert_exit_fail() {
  local label="$1"; shift
  if ! "$@" > /dev/null 2>&1; then
    pass "$label"
  else
    fail "$label (expected non-zero exit)"
  fi
}

# ---------------------------------------------------------------------------
echo "=== hn-top10.sh ==="

echo "--- Output structure ---"

OUTPUT=$(bash "${SCRIPT_DIR}/hn-top10.sh")

# Valid JSON array
if echo "$OUTPUT" | jq -e 'type == "array"' > /dev/null 2>&1; then
  pass "output is a JSON array"
else
  fail "output is not a JSON array"
fi

# Exactly 10 items
COUNT=$(echo "$OUTPUT" | jq 'length')
if [ "$COUNT" -eq 10 ]; then
  pass "array has exactly 10 items"
else
  fail "array has $COUNT items (expected 10)"
fi

# Each item has id, title, url fields
if echo "$OUTPUT" | jq -e '[.[] | has("id","title","url")] | all' > /dev/null 2>&1; then
  pass "all items have id, title, url fields"
else
  fail "some items are missing id, title, or url"
fi

# id values are numbers
if echo "$OUTPUT" | jq -e '[.[] | .id | type == "number"] | all' > /dev/null 2>&1; then
  pass "all id values are numbers"
else
  fail "some id values are not numbers"
fi

# title values are non-empty strings
if echo "$OUTPUT" | jq -e '[.[] | .title | (type == "string" and length > 0)] | all' > /dev/null 2>&1; then
  pass "all title values are non-empty strings"
else
  fail "some title values are empty or not strings"
fi

# ---------------------------------------------------------------------------
echo ""
echo "=== hn-summary.sh ==="

echo "--- --help flag ---"

HELP_OUTPUT=$(bash "${SCRIPT_DIR}/hn-summary.sh" --help 2>&1)
if echo "$HELP_OUTPUT" | grep -q "使い方"; then
  pass "--help prints usage"
else
  fail "--help did not print expected usage text"
fi

HELP_EXIT=$(bash "${SCRIPT_DIR}/hn-summary.sh" --help > /dev/null 2>&1; echo $?)
if [ "$HELP_EXIT" -eq 0 ]; then
  pass "--help exits with code 0"
else
  fail "--help exited with code $HELP_EXIT"
fi

echo "--- Claude dependency ---"

if command -v claude > /dev/null 2>&1; then
  pass "claude CLI is available"

  SUMMARY=$(bash "${SCRIPT_DIR}/hn-summary.sh" 2>/dev/null)

  if echo "$SUMMARY" | grep -q "# Hacker News"; then
    pass "summary contains expected Markdown header"
  else
    fail "summary missing expected Markdown header"
  fi

  TODAY="$(date '+%Y-%m-%d')"
  if echo "$SUMMARY" | grep -q "$TODAY"; then
    pass "summary contains today's date ($TODAY)"
  else
    fail "summary does not contain today's date ($TODAY)"
  fi

  if echo "$SUMMARY" | grep -q "トレンドまとめ"; then
    pass "summary contains trend section"
  else
    fail "summary missing trend section (トレンドまとめ)"
  fi
else
  echo "  SKIP: claude CLI not found — skipping hn-summary.sh output tests"
fi

# ---------------------------------------------------------------------------
echo ""
echo "=== Results ==="
echo "  Passed: $PASS"
echo "  Failed: $FAIL"

[ "$FAIL" -eq 0 ]
