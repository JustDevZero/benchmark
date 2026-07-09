#!/usr/bin/env bash
# Runs `ab` against a set of URLs and appends one CSV row per URL.
#
# URL sources (combinable):
#   URLS="https://a https://b"   - inline, space separated
#   FILE=urls.txt                - one URL per line, '#' comments allowed
#   SITEMAP=https://site/sitemap.xml - discovered from a sitemap (follows
#                                       <sitemapindex> one level deep)
#
# Tuning:
#   N=100          number of requests per URL (ab -n)
#   C=10           concurrency per URL (ab -c)
#   TIMEOUT=30     ab -s timeout in seconds
#   LIMIT=20       max URLs pulled from a sitemap (safety net)
#   EXTRA_AB_ARGS  passed through to ab verbatim (e.g. "-k" for keep-alive)
#   OUT            output CSV path (default: results/<timestamp>.csv)

set -euo pipefail

N="${N:-100}"
C="${C:-10}"
TIMEOUT="${TIMEOUT:-30}"
LIMIT="${LIMIT:-20}"
EXTRA_AB_ARGS="${EXTRA_AB_ARGS:-}"
OUT="${OUT:-results/$(date +%Y%m%d-%H%M%S).csv}"

mkdir -p "$(dirname "$OUT")"

declare -a TARGET_URLS=()

add_url() {
    local u="$1"
    [[ -z "$u" ]] && return
    [[ "$u" == \#* ]] && return
    TARGET_URLS+=("$u")
}

# --- URLS ---------------------------------------------------------------
if [[ -n "${URLS:-}" ]]; then
    for u in $URLS; do add_url "$u"; done
fi

# --- FILE ----------------------------------------------------------------
if [[ -n "${FILE:-}" ]]; then
    if [[ ! -f "$FILE" ]]; then
        echo "FILE=$FILE not found" >&2
        exit 1
    fi
    while IFS= read -r line; do
        line="$(echo "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
        add_url "$line"
    done < "$FILE"
fi

# --- SITEMAP ---------------------------------------------------------------
# Recursive — handles any nesting depth (index of indexes, etc.), not just
# one level. Guards against cycles/duplicates with SITEMAP_SEEN.
declare -A SITEMAP_SEEN=()
SITEMAP_MAX_DEPTH="${SITEMAP_MAX_DEPTH:-10}"

fetch_locs() {
    # Extracts every <loc>...</loc> value from a sitemap XML document on stdin.
    grep -o '<loc>[^<]*</loc>' | sed -e 's/<loc>//' -e 's/<\/loc>//'
}

fetch_sitemap_urls() {
    local sitemap_url="$1"
    local depth="${2:-0}"

    if [[ -n "${SITEMAP_SEEN[$sitemap_url]:-}" ]]; then
        return
    fi
    SITEMAP_SEEN[$sitemap_url]=1

    if [[ "$depth" -gt "$SITEMAP_MAX_DEPTH" ]]; then
        echo "  max sitemap nesting depth ($SITEMAP_MAX_DEPTH) reached at $sitemap_url, skipping" >&2
        return
    fi

    echo "$(printf '  %.0s' $(seq 1 "$depth"))fetching sitemap: $sitemap_url" >&2
    local xml
    xml="$(curl -fsSL --max-time "$TIMEOUT" "$sitemap_url" || true)"
    [[ -z "$xml" ]] && return

    if echo "$xml" | grep -q '<sitemapindex'; then
        while IFS= read -r child; do
            [[ -z "$child" ]] && continue
            fetch_sitemap_urls "$child" "$((depth + 1))"
        done <<< "$(echo "$xml" | fetch_locs)"
    else
        while IFS= read -r loc; do
            add_url "$loc"
        done <<< "$(echo "$xml" | fetch_locs)"
    fi
}

if [[ -n "${SITEMAP:-}" ]]; then
    fetch_sitemap_urls "$SITEMAP" 0
fi

if [[ ${#TARGET_URLS[@]} -eq 0 ]]; then
    echo "No URLs to benchmark. Set URLS=, FILE= and/or SITEMAP=." >&2
    exit 1
fi

# Dedup while preserving order.
declare -A SEEN=()
declare -a DEDUPED=()
for u in "${TARGET_URLS[@]}"; do
    if [[ -z "${SEEN[$u]:-}" ]]; then
        SEEN[$u]=1
        DEDUPED+=("$u")
    fi
done
TARGET_URLS=("${DEDUPED[@]}")

if [[ -n "${SITEMAP:-}" && ${#TARGET_URLS[@]} -gt $LIMIT ]]; then
    echo "Sitemap yielded ${#TARGET_URLS[@]} URLs, sampling $LIMIT at random across all sitemaps (override with LIMIT=N)" >&2
    # A plain front-slice would keep only URLs from whichever sitemap file
    # got fetched first (e.g. Black Pearl chunks have up to 5000 URLs each,
    # so LIMIT=20 would silently drop every other language/chunk). Shuffle
    # first so the sample spans all discovered sitemaps.
    mapfile -t TARGET_URLS < <(printf '%s\n' "${TARGET_URLS[@]}" | shuf -n "$LIMIT")
fi

echo "Benchmarking ${#TARGET_URLS[@]} URL(s), n=$N c=$C -> $OUT" >&2

if [[ ! -f "$OUT" ]]; then
    echo "timestamp,url,requests,concurrency,complete_requests,failed_requests,requests_per_sec,time_per_request_ms,transfer_rate_kbps,p50_ms,p95_ms,p99_ms" > "$OUT"
fi

for url in "${TARGET_URLS[@]}"; do
    echo ">>> $url" >&2
    ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    set +e
    ab_output="$(ab -n "$N" -c "$C" -s "$TIMEOUT" $EXTRA_AB_ARGS "$url" 2>&1)"
    ab_status=$?
    set -e

    if [[ $ab_status -ne 0 ]]; then
        echo "  ab failed for $url (exit $ab_status):" >&2
        echo "$ab_output" | tail -5 >&2
        echo "${ts},${url},${N},${C},0,${N},0,0,0,0,0,0" >> "$OUT"
        continue
    fi

    complete_requests="$(echo "$ab_output" | awk -F: '/^Complete requests/ {gsub(/ /,"",$2); print $2}')"
    failed_requests="$(echo "$ab_output"   | awk -F: '/^Failed requests/ {gsub(/ /,"",$2); print $2}')"
    rps="$(echo "$ab_output"               | awk -F: '/^Requests per second/ {print $2}' | awk '{print $1}')"
    tpr="$(echo "$ab_output"               | awk -F: '/^Time per request/ {print $2}' | head -1 | awk '{print $1}')"
    transfer_rate="$(echo "$ab_output"     | awk -F: '/^Transfer rate/ {print $2}' | awk '{print $1}')"
    p50="$(echo "$ab_output" | awk '/^ *50% / {print $2}')"
    p95="$(echo "$ab_output" | awk '/^ *95% / {print $2}')"
    p99="$(echo "$ab_output" | awk '/^ *99% / {print $2}')"

    echo "${ts},${url},${N},${C},${complete_requests:-0},${failed_requests:-0},${rps:-0},${tpr:-0},${transfer_rate:-0},${p50:-0},${p95:-0},${p99:-0}" >> "$OUT"
done

echo "Done. Results appended to $OUT" >&2
