# pobieranie danych z API PSE i Open-Meteo
# tylko standardowa biblioteka, wiec mozna odpalic lokalnie bez GCP:
#   python3 sources.py 2026-11-13
import json
import time
import urllib.parse
import urllib.request
from datetime import date, timedelta

PSE_BASE = "https://api.raporty.pse.pl/api"
PSE_SOURCES = (
    "rce-pln",       # cena energii PLN/MWh co 15 min
    "his-wlk-cal",   # pv, wiatr, zapotrzebowanie itd.
    "kse-load",      # zapotrzebowanie prognoza / wykonanie
    "gen-jw",        # produkcja per blok elektrowni (jest tu Karolin)
)
WEATHER_SOURCE = "weather-poznan"
ALL_SOURCES = PSE_SOURCES + (WEATHER_SOURCE,)

POZNAN_LAT, POZNAN_LON = 52.41, 16.93
WEATHER_VARS = ("temperature_2m", "wind_speed_100m", "shortwave_radiation", "cloud_cover")
OPEN_METEO_FORECAST = "https://api.open-meteo.com/v1/forecast"
OPEN_METEO_ARCHIVE = "https://archive-api.open-meteo.com/v1/archive"
# archiwum ma kilka dni opoznienia, wiec dla swiezych dat bierzemy forecast
# (forecast tez zwraca przeszlosc do ok. 3 mies. wstecz)
ARCHIVE_AFTER_DAYS = 10

USER_AGENT = "cdv-bigdata-student-project/1.0"
PAGE_SIZE = 1000  # bez tego PSE zwraca tylko 100 rekordow


def _get_json(url: str, retries: int = 4) -> dict:
    for attempt in range(retries):
        try:
            req = urllib.request.Request(
                url, headers={"User-Agent": USER_AGENT, "Accept": "application/json"}
            )
            with urllib.request.urlopen(req, timeout=60) as resp:
                return json.load(resp)
        except Exception:
            if attempt == retries - 1:
                raise
            time.sleep(2 ** attempt * 2)  # 2s, 4s, 8s
    raise AssertionError("unreachable")


def fetch_pse(endpoint: str, day: date) -> list[dict]:
    # gen-jw ma ~10k rekordow na dzien, trzeba isc po nextLink
    flt = urllib.parse.quote(f"business_date eq '{day.isoformat()}'")
    url = f"{PSE_BASE}/{endpoint}?$filter={flt}&$first={PAGE_SIZE}"
    records: list[dict] = []
    while url:
        page = _get_json(url)
        if "error" in page:
            raise RuntimeError(f"PSE {endpoint} {day}: {page['error']}")
        records.extend(page.get("value", []))
        url = page.get("nextLink")
    return records


def fetch_weather(day: date, today: date) -> list[dict]:
    # pogoda godzinowa, czas w UTC
    params = {
        "latitude": POZNAN_LAT,
        "longitude": POZNAN_LON,
        "start_date": day.isoformat(),
        "end_date": day.isoformat(),
        "hourly": ",".join(WEATHER_VARS),
        "timezone": "UTC",
    }
    base = OPEN_METEO_ARCHIVE if (today - day).days > ARCHIVE_AFTER_DAYS else OPEN_METEO_FORECAST
    data = _get_json(f"{base}?{urllib.parse.urlencode(params)}")
    if data.get("error"):
        raise RuntimeError(f"Open-Meteo {day}: {data.get('reason')}")
    hourly = data["hourly"]
    # api zwraca osobne listy dla kazdej zmiennej, sklejamy w rekordy per godzina
    return [
        {"time": t, **{v: hourly[v][i] for v in WEATHER_VARS},
         "latitude": data["latitude"], "longitude": data["longitude"], "api": base}
        for i, t in enumerate(hourly["time"])
    ]


def fetch(source: str, day: date, today: date) -> list[dict]:
    if source in PSE_SOURCES:
        return fetch_pse(source, day)
    if source == WEATHER_SOURCE:
        return fetch_weather(day, today)
    raise ValueError(f"Nieznane źródło: {source}")


if __name__ == "__main__":
    import sys

    d = date.fromisoformat(sys.argv[1]) if len(sys.argv) > 1 else date.today() - timedelta(days=1)
    for s in ALL_SOURCES:
        recs = fetch(s, d, date.today())
        print(f"{s:15} {d}  rekordów: {len(recs):6}  przykład: {json.dumps(recs[0], ensure_ascii=False)[:150] if recs else '-'}")
