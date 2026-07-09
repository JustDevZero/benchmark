# Benchmark (ab)

Local-only load testing with Apache Bench (`ab`), run via Docker so nothing
needs to be installed on the host. Not tracked in git.

## Setup

```bash
make build
```

## Usage

```bash
# Explicit URLs
make urls URLS="https://example.com/ https://example.com/other" N=100 C=10

# From a file (default: urls.txt, one URL per line, '#' comments allowed)
make file FILE=urls.txt N=100 C=10

# From a sitemap (follows a <sitemapindex> one level deep automatically)
make sitemap SITEMAP=https://your-site/sitemap.xml LIMIT=20 N=100 C=10

# Combine sources freely
make bench URLS="https://example.com/" FILE=urls.txt SITEMAP=https://your-site/sitemap.xml
```

Every run appends one CSV row per URL to `results/<timestamp>.csv` (or
`results/<name>.csv` if you pass `OUT=<name>.csv`), with requests/sec,
mean time per request, transfer rate and the 50/95/99th percentile
latencies.

`make clean` removes all saved CSVs.

## Tunables

| Var | Default | Meaning |
|-----|---------|---------|
| `N` | 100 | requests per URL (`ab -n`) |
| `C` | 10 | concurrency per URL (`ab -c`) |
| `TIMEOUT` | 30 | `ab -s` timeout in seconds |
| `LIMIT` | 20 | safety cap on URLs pulled from a sitemap — randomly sampled across all discovered sitemaps/chunks, not just the first one |
| `EXTRA_AB_ARGS` | — | passed straight through to `ab`, e.g. `EXTRA_AB_ARGS="-k -l"` |
| `OUT` | timestamped | CSV filename under `results/` |

## Networking

The container runs with `network_mode: host` by default, so it can hit
`http://localhost:<port>` (a dev server running on the host) as well as any
remote `https://` URL. Override with `NETWORK_MODE=bridge` if host
networking isn't available in your setup.

## Notes

- `ab` counts a request as "failed" if the response `Content-Length` isn't
  identical across requests (common on compressed/dynamic pages) — this
  shows up in the `failed_requests` column even when every response was a
  real 200 OK. Pass `EXTRA_AB_ARGS="-l"` to make `ab` ignore length
  differences if that's noisy for your target.
- Be considerate with `N`/`C`/`LIMIT` against production — this hits real
  URLs with real load.
