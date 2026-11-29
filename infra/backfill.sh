#!/usr/bin/env bash
# pobranie historii (odpalamy raz), uzywa tej samej funkcji co codzienny ingest
#   PROJECT_ID=moj-projekt ./infra/backfill.sh 2024-06-14 2026-11-13
# domyslnie od 2024-06-14 (od tego dnia PSE ma dane) do wczoraj
# date -d dziala tylko na linuxie / cloud shell, na macu nie
# reszta dzieje sie sama: plik w landing -> bronze -> silver/gold
set -euo pipefail

: "${PROJECT_ID:?Ustaw PROJECT_ID}"
REGION="${REGION:-europe-central2}"
PARALLEL="${PARALLEL:-3}"  # wiecej nie dawac, to darmowe api
START="${1:-2024-06-14}"
END="${2:-$(date -I -d yesterday)}"

URL="$(gcloud functions describe energy-ingest --gen2 --region="$REGION" --project="$PROJECT_ID" --format='value(serviceConfig.uri)')"
export URL

call_ingest() {
  local d="$1" out
  out="$(curl -sS -m 600 -X POST \
    -H "Authorization: Bearer $(gcloud auth print-identity-token)" \
    -H "Content-Type: application/json" \
    -d "{\"date\": \"$d\"}" "$URL" || echo '{"error": "curl failed"}')"
  echo "$d $out"
}
export -f call_ingest

dates() {
  local d="$START"
  while [[ ! "$d" > "$END" ]]; do
    echo "$d"
    d="$(date -I -d "$d + 1 day")"
  done
}

dates | xargs -P "$PARALLEL" -I{} bash -c 'call_ingest {}' | tee "backfill_$(date +%Y%m%d_%H%M%S).log"
echo "Gotowe. Dni z błędami: grep '\"errors\": {\"' backfill_*.log - uruchomcie je ponownie."
