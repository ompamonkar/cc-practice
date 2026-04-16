#!/bin/bash
set -euo pipefail

MAX_RETRIES=3
RETRY_DELAY=2

curl_with_retry() {
  local url="$1"
  local attempt=1
  local response

  while [ $attempt -le $MAX_RETRIES ]; do
    response=$(curl -s -w "\n%{http_code}" --max-time 10 "$url")
    local http_code
    http_code=$(echo "$response" | tail -1)
    local body
    body=$(echo "$response" | head -n -1)

    if [ "$http_code" -eq 200 ] && [ -n "$body" ] && [ "$body" != "null" ]; then
      echo "$body"
      return 0
    fi

    if [ "$http_code" -eq 429 ]; then
      echo "Rate limited (attempt $attempt/$MAX_RETRIES), waiting ${RETRY_DELAY}s..." >&2
    elif [ "$http_code" -eq 000 ]; then
      echo "Network error (attempt $attempt/$MAX_RETRIES), waiting ${RETRY_DELAY}s..." >&2
    else
      echo "Unexpected response HTTP $http_code (attempt $attempt/$MAX_RETRIES), waiting ${RETRY_DELAY}s..." >&2
    fi

    sleep $RETRY_DELAY
    RETRY_DELAY=$((RETRY_DELAY * 2))
    attempt=$((attempt + 1))
  done

  echo "Failed to fetch $url after $MAX_RETRIES attempts" >&2
  return 1
}

top_ids=$(curl_with_retry "https://hacker-news.firebaseio.com/v0/topstories.json") || exit 1

echo "$top_ids" \
  | jq '.[0:10][]' \
  | while read -r id; do
      sleep 1
      curl_with_retry "https://hacker-news.firebaseio.com/v0/item/${id}.json" || exit 1
    done \
  | jq -s '[.[] | {id, title, url, comments: (.descendants // 0)}]'
