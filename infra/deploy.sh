#!/usr/bin/env bash
# deploy calego projektu, najlepiej odpalac z Cloud Shell
#   PROJECT_ID=moj-projekt ./infra/deploy.sh            -> wszystko
#   PROJECT_ID=moj-projekt ./infra/deploy.sh functions  -> tylko wybrany krok
#
# kroki i kto robi (ZADANIA.md):
#   apis, iam, bucket, scheduler  - Osoba 1
#   functions                     - Osoba 2
#   bigquery, queries             - Osoba 3
#
# mozna odpalac kilka razy, istniejace rzeczy sie aktualizuja
set -euo pipefail

: "${PROJECT_ID:?Ustaw PROJECT_ID, np. PROJECT_ID=moj-projekt ./infra/deploy.sh}"
REGION="${REGION:-europe-central2}"   # warszawa
BUCKET="${BUCKET:-${PROJECT_ID}-energy-landing}"
SA_NAME="energy-pipeline"
SA="${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

gcloud config set project "$PROJECT_ID" >/dev/null
PROJECT_NUMBER="$(gcloud projects describe "$PROJECT_ID" --format='value(projectNumber)')"

step_apis() {
  echo "==> apis: włączam API"
  gcloud services enable \
    storage.googleapis.com bigquery.googleapis.com bigquerydatatransfer.googleapis.com \
    cloudfunctions.googleapis.com run.googleapis.com cloudbuild.googleapis.com \
    artifactregistry.googleapis.com eventarc.googleapis.com pubsub.googleapis.com \
    cloudscheduler.googleapis.com logging.googleapis.com compute.googleapis.com
}

step_iam() {
  echo "==> iam: konto serwisowe i uprawnienia"
  gcloud iam service-accounts describe "$SA" >/dev/null 2>&1 \
    || gcloud iam service-accounts create "$SA_NAME" --display-name="Energy pipeline"
  for role in roles/bigquery.dataEditor roles/bigquery.jobUser roles/eventarc.eventReceiver roles/run.invoker; do
    gcloud projects add-iam-policy-binding "$PROJECT_ID" \
      --member="serviceAccount:$SA" --role="$role" --condition=None >/dev/null
  done
  # bez tego trigger z GCS w eventarc nie dziala (GCS wysyla eventy przez pub/sub)
  local gcs_agent
  gcs_agent="$(gcloud storage service-agent --project="$PROJECT_ID")"
  gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$gcs_agent" --role=roles/pubsub.publisher --condition=None >/dev/null
  # w nowych projektach bez tego deploy funkcji wywala blad cloud build
  gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${PROJECT_NUMBER}-compute@developer.gserviceaccount.com" \
    --role=roles/cloudbuild.builds.builder --condition=None >/dev/null
  # zeby scheduled queries mogly chodzic jako nasze konto serwisowe
  gcloud beta services identity create --service=bigquerydatatransfer.googleapis.com --project="$PROJECT_ID" >/dev/null
  gcloud iam service-accounts add-iam-policy-binding "$SA" \
    --member="serviceAccount:service-${PROJECT_NUMBER}@gcp-sa-bigquerydatatransfer.iam.gserviceaccount.com" \
    --role=roles/iam.serviceAccountTokenCreator >/dev/null
}

step_bucket() {
  echo "==> bucket: landing zone + reguła lifecycle"
  gcloud storage buckets describe "gs://$BUCKET" >/dev/null 2>&1 \
    || gcloud storage buckets create "gs://$BUCKET" --location="$REGION" --uniform-bucket-level-access
  gcloud storage buckets update "gs://$BUCKET" --lifecycle-file="$ROOT/infra/lifecycle.json"
  gcloud storage buckets add-iam-policy-binding "gs://$BUCKET" \
    --member="serviceAccount:$SA" --role=roles/storage.objectAdmin >/dev/null
}

step_bigquery() {
  echo "==> bigquery: datasety i tabele"
  bq query --project_id="$PROJECT_ID" --location="$REGION" --use_legacy_sql=false < "$ROOT/sql/00_setup.sql"
}

step_functions() {
  echo "==> functions: energy-ingest (http, odpala ja scheduler)"
  gcloud functions deploy energy-ingest \
    --gen2 --region="$REGION" --runtime=python312 \
    --source="$ROOT/functions/ingest" --entry-point=ingest \
    --trigger-http --no-allow-unauthenticated \
    --service-account="$SA" \
    --set-env-vars="LANDING_BUCKET=$BUCKET" \
    --timeout=540s --memory=512Mi --max-instances=3

  echo "==> functions: energy-load-bronze (odpala sie na nowy plik w buckecie)"
  gcloud functions deploy energy-load-bronze \
    --gen2 --region="$REGION" --runtime=python312 \
    --source="$ROOT/functions/load_bronze" --entry-point=load_bronze \
    --trigger-event-filters="type=google.cloud.storage.object.v1.finalized" \
    --trigger-event-filters="bucket=$BUCKET" \
    --trigger-location="$REGION" \
    --trigger-service-account="$SA" \
    --service-account="$SA" \
    --set-env-vars="BQ_TABLE=$PROJECT_ID.bronze.raw_records" \
    --retry --timeout=300s --memory=512Mi --max-instances=5
}

ingest_url() {
  gcloud functions describe energy-ingest --gen2 --region="$REGION" --format='value(serviceConfig.uri)'
}

step_scheduler() {
  echo "==> scheduler: zadania Cloud Scheduler"
  local url
  url="$(ingest_url)"
  recreate_job() {  # nazwa, cron, body JSON
    gcloud scheduler jobs delete "$1" --location="$REGION" --quiet >/dev/null 2>&1 || true
    gcloud scheduler jobs create http "$1" \
      --location="$REGION" --schedule="$2" --time-zone="Europe/Warsaw" \
      --uri="$url" --http-method=POST \
      --headers="Content-Type=application/json" --message-body="$3" \
      --oidc-service-account-email="$SA" --oidc-token-audience="$url" \
      --attempt-deadline=540s --max-retry-attempts=3 --min-backoff=5m
  }
  # rano wszystko za wczoraj
  recreate_job energy-ingest-yesterday "0 6 * * *" '{"date_offset": -1}'
  # ceny na jutro PSE wrzuca ok. 14, wiec bierzemy o 15:30
  recreate_job energy-ingest-tomorrow "30 15 * * *" '{"date_offset": 1, "sources": "rce-pln,weather-poznan"}'
}

step_queries() {
  echo "==> queries: scheduled queries (godziny sa w UTC!)"
  recreate_scheduled_query() {  # nazwa, harmonogram, plik SQL
    local existing params
    existing="$(bq ls --transfer_config --transfer_location="$REGION" --project_id="$PROJECT_ID" --format=json 2>/dev/null \
      | python3 -c 'import sys,json; d=sys.stdin.read().strip(); print(next((c["name"] for c in (json.loads(d) if d else []) if c.get("displayName")==sys.argv[1]), ""))' "$1")"
    if [[ -n "$existing" ]]; then bq rm -f --transfer_config "$existing"; fi
    params="$(python3 -c 'import json,sys; print(json.dumps({"query": open(sys.argv[1], encoding="utf-8").read()}))' "$3")"
    bq mk --transfer_config \
      --project_id="$PROJECT_ID" --location="$REGION" \
      --data_source=scheduled_query \
      --display_name="$1" --schedule="$2" \
      --service_account_name="$SA" \
      --params="$params"
  }
  recreate_scheduled_query energy-pipeline "every 3 hours" "$ROOT/sql/pipeline.sql"
  recreate_scheduled_query energy-data-quality "every day 08:00" "$ROOT/sql/data_quality.sql"
}

ALL_STEPS=(apis iam bucket bigquery functions scheduler queries)
STEPS=("$@")
[[ ${#STEPS[@]} -eq 0 ]] && STEPS=("${ALL_STEPS[@]}")

for s in "${STEPS[@]}"; do
  if [[ ! " ${ALL_STEPS[*]} " =~ " $s " ]]; then
    echo "Nieznany krok: $s (dostępne: ${ALL_STEPS[*]})" >&2
    exit 1
  fi
  "step_$s"
done

cat <<EOF

Gotowe: ${STEPS[*]}
  Landing zone: gs://$BUCKET/landing/
EOF
