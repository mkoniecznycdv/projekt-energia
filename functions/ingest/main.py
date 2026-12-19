# funkcja HTTP odpalana przez Cloud Scheduler
# pobiera dane z API i wrzuca je bez zmian do landing zone:
#   gs://<bucket>/landing/<source>/business_date=<data>/<source>_<data>_<run>.ndjson
#
# parametry (body json albo query string):
#   date        - konkretny dzien, np. przy backfillu
#   date_offset - wzgledem dzisiaj (czas PL), domyslnie -1 czyli wczoraj
#   sources     - zrodla po przecinku, domyslnie wszystkie
import json
import os
from datetime import date, datetime, timedelta, timezone
from zoneinfo import ZoneInfo

import functions_framework
from google.cloud import storage

import sources

LANDING_BUCKET = os.environ["LANDING_BUCKET"]
WARSAW = ZoneInfo("Europe/Warsaw")

_storage = storage.Client()


def _response(body: dict, status: int):
    return json.dumps(body, ensure_ascii=False), status, {"Content-Type": "application/json"}


@functions_framework.http
def ingest(request):
    args = {**request.args, **(request.get_json(silent=True) or {})}
    today = datetime.now(WARSAW).date()
    try:
        day = (
            date.fromisoformat(args["date"])
            if args.get("date")
            else today + timedelta(days=int(args.get("date_offset", -1)))
        )
        names = [s.strip() for s in str(args.get("sources", ",".join(sources.ALL_SOURCES))).split(",") if s.strip()]
        unknown = set(names) - set(sources.ALL_SOURCES)
        if unknown:
            raise ValueError(f"Nieznane źródła: {sorted(unknown)}")
    except (ValueError, TypeError) as exc:
        return _response({"error": str(exc)}, 400)

    bucket = _storage.bucket(LANDING_BUCKET)
    run_ts = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    written, errors = {}, {}

    for source in names:
        try:
            records = sources.fetch(source, day, today)
            if source in sources.PSE_SOURCES and 0 < len(records) < 92:
                print(json.dumps({"severity": "WARNING",
                                "message": f"{source} {day}: tylko {len(records)} rekordow"}))
        except Exception as exc:  # jak jedno zrodlo padnie to reszta i tak leci
            errors[source] = repr(exc)
            continue
        if not records:  # np. cen na jutro jeszcze nie ma
            written[source] = 0
            continue
        path = f"landing/{source}/business_date={day.isoformat()}/{source}_{day.isoformat()}_{run_ts}.ndjson"
        payload = "\n".join(json.dumps(r, ensure_ascii=False) for r in records) + "\n"
        bucket.blob(path).upload_from_string(payload, content_type="application/x-ndjson")
        written[source] = len(records)

    body = {"business_date": day.isoformat(), "written": written, "errors": errors}
    print(json.dumps(body, ensure_ascii=False))
    # przy 500 scheduler sprobuje jeszcze raz
    return _response(body, 500 if errors else 200)
