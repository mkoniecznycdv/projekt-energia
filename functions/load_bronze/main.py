# funkcja odpalana przez Eventarc jak w buckecie pojawi sie nowy plik
# laduje plik ndjson z landing zone do bronze.raw_records
# 1 wiersz = 1 rekord z api (payload jako tekst, bez zmian) + metadane
#
# uzywamy load joba bo batch w BQ jest darmowy (streaming jest platny)
# duplikaty sa ok, wywalamy je dopiero w silver
import json
import os
import re
from datetime import datetime, timezone

import functions_framework
from google.cloud import bigquery, storage

BQ_TABLE = os.environ["BQ_TABLE"]  # np. projekt.bronze.raw_records

# bierzemy tylko pliki z landing/, zrodlo i date wyciagamy ze sciezki
PATH_RE = re.compile(
    r"^landing/(?P<source>[a-z0-9-]+)/business_date=(?P<day>\d{4}-\d{2}-\d{2})/[^/]+\.ndjson$"
)

# musi sie zgadzac ze schematem w sql/00_setup.sql
SCHEMA = [
    bigquery.SchemaField("source", "STRING", mode="REQUIRED"),
    bigquery.SchemaField("business_date", "DATE", mode="REQUIRED"),
    bigquery.SchemaField("payload", "STRING", mode="REQUIRED"),
    bigquery.SchemaField("source_file", "STRING", mode="REQUIRED"),
    bigquery.SchemaField("ingested_at", "TIMESTAMP", mode="REQUIRED"),
]

_storage = storage.Client()
_bq = bigquery.Client()


@functions_framework.cloud_event
def load_bronze(event):
    bucket_name = event.data["bucket"]
    name = event.data["name"]
    match = PATH_RE.match(name)
    if not match:
        print(f"Pomijam plik spoza landing zone: {name}")
        return

    text = _storage.bucket(bucket_name).blob(name).download_as_text(encoding="utf-8")
    ingested_at = datetime.now(timezone.utc).isoformat()
    source_file = f"gs://{bucket_name}/{name}"

    rows = []
    for line_no, line in enumerate(text.splitlines(), start=1):
        if not line.strip():
            continue
        json.loads(line)  # jak plik jest zepsuty to ma sie wywalic
        rows.append({
            "source": match["source"],
            "business_date": match["day"],
            "payload": line,
            "source_file": source_file,
            "ingested_at": ingested_at,
        })

    if not rows:
        print(f"Pusty plik: {source_file}")
        return

    job = _bq.load_table_from_json(
        rows,
        BQ_TABLE,
        job_config=bigquery.LoadJobConfig(schema=SCHEMA, write_disposition="WRITE_APPEND"),
    )
    job.result()  # jak sie wywali to eventarc ponowi (deploy z --retry)
    print(f"Załadowano {len(rows)} wierszy z {source_file} do {BQ_TABLE}")
