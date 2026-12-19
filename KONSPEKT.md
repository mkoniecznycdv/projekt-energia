# Konspekt projektu: „Kiedy ładować?”

**Optymalizacja kosztu ładowania floty aut elektrycznych na podstawie danych z polskiego systemu energetycznego**

Big Data, laboratoria, rok akademicki 2026/27 · Projekt zespołowy w Google Cloud Platform · Obrona: 23.01.2027, CDV N.103

---

## 1. Skład zespołu i role

| Osoba | Rola | Zakres odpowiedzialności |
|---|---|---|
| Nikodem Sobieś | **Admin / Cloud Engineer** | projekt GCP, IAM i konto serwisowe, budżet i alerty, bucket, Cloud Scheduler, monitoring |
| Natalia Tomkowiak | **Developer: pozyskanie danych** | funkcje Cloud Run (pobieranie z API, ładowanie do bronze), backfill historii |
| Mikołaj Konieczny | **Developer: BigQuery** | warstwy silver i gold, optymalizacja (partycje, klastry, MERGE przyrostowy) |
| Daria Babich | **PM + analityk / tester** | problem biznesowy, harmonogram, testy jakości danych, dashboard, wnioski, prezentacja, kontakt z prowadzącą |

Zespół liczy 4 osoby (wymagane min. 5); skład uzgadniamy z prowadzącą. Szczegółowy podział zadań: [ZADANIA.md](ZADANIA.md).

## 2. Problem biznesowy

Poznańska firma kurierska ma flotę **20 elektrycznych aut dostawczych**. Dziś kierowcy podłączają je po powrocie z trasy, ok. 17:00. To godziny wieczornego szczytu, kiedy energia jest najdroższa, a w miksie dominuje węgiel.

Od 2024 r. ceny energii w Polsce zmieniają się **co 15 minut**, a ceny na kolejny dzień są publikowane dzień wcześniej. Firma chce wiedzieć:

1. **W których godzinach i dniach tygodnia energia jest najtańsza?**
2. **Ile oszczędzi**, jeśli przesunie ładowanie z 17:00 na najtańsze 4-godzinne okno?
3. **Kiedy energia jest najbardziej „zielona”** (największy udział wiatru i słońca)? To argument ESG / marketingowy.
4. **Jak pogoda w Poznaniu** (wiatr, nasłonecznienie, temperatura) wpływa na cenę?
5. Akcent lokalny: jak produkcja **EC Karolin** (poznańska elektrociepłownia) zależy od temperatury w mieście.

**Wynik działania potoku:** codziennie po południu (najpóźniej ok. 3 h po publikacji cen) gotowa jest rekomendacja na jutro, np. „ładuj od 11:00 do 15:00, oszczędność X zł względem 17:00”, oraz dashboard z analizą historyczną.

**Mierniki (KPI):** średnia oszczędność PLN/dobę i PLN/rok, różnica udziału OZE (najtańsze okno vs. 17:00), liczba dni z ujemnymi cenami.

## 3. Dane źródłowe

| Źródło | Endpoint | Zawartość | Częstotliwość | Wolumen |
|---|---|---|---|---|
| **PSE** (Polskie Sieci Elektroenergetyczne), `api.raporty.pse.pl` | `rce-pln` | rynkowa cena energii, PLN/MWh | 15 min | 96 rek./dzień |
| | `his-wlk-cal` | miks produkcji: fotowoltaika, wiatr, zapotrzebowanie, wymiana z zagranicą | 15 min | 96 rek./dzień |
| | `kse-load` | zapotrzebowanie: prognoza vs. wykonanie | 15 min | 96 rek./dzień |
| | `gen-jw` | produkcja **każdego bloku elektrowni** (ok. 100 bloków, m.in. Karolin, Bełchatów, Opole) | 15 min | **10–14 tys. rek./dzień** |
| **Open-Meteo** | forecast + archive | pogoda w Poznaniu: temperatura, wiatr na 100 m, nasłonecznienie, zachmurzenie | 1 h | 24 rek./dzień |

- Oba API są **darmowe, publiczne, bez klucza** i zwracają JSON. Działanie sprawdzone 14.11.2026.
- **Historia od 14.06.2024**, czyli ok. 2,5 roku: ok. **10 mln rekordów** do pobrania przez API.
- Dane PSE są ogólnopolskie (jedna cena dla całego kraju). Poznań reprezentują pogoda i EC Karolin.

## 4. Architektura

Wykorzystujemy **6 serwisów GCP**: Cloud Scheduler, Cloud Run Functions, Cloud Storage, Eventarc, BigQuery (z Scheduled Queries) i Looker Studio.

```
 API PSE + Open-Meteo
        │
        ▼
 Cloud Scheduler ──(06:00 i 15:30)──▶ Cloud Run Function "energy-ingest"
                                              │ surowy JSON (NDJSON), bez zmian
                                              ▼
                                Cloud Storage: landing zone
                                landing/<źródło>/business_date=<data>/*.ndjson
                                              │ Eventarc: nowy plik
                                              ▼
                                Cloud Run Function "energy-load-bronze"
                                              │ load job (darmowy)
                                              ▼
 ┌──────────────────────────── BigQuery ─────────────────────────────┐
 │  BRONZE   bronze.raw_records       surowe rekordy + metadane      │
 │     │     Scheduled Query co 3 h (MERGE przyrostowy)              │
 │     ▼                                                             │
 │  SILVER   prices · generation_mix · system_load ·                 │
 │           unit_generation · weather_poznan                        │
 │     │                                                             │
 │     ▼                                                             │
 │  GOLD     energy_15min · charging_windows ·                       │
 │           daily_best_window · karolin_daily                       │
 └───────────────────────────────────────────────────────────────────┘
                                              │
                                              ▼
                                Looker Studio: dashboard
```

## 5. Architektura medalionowa

| Warstwa | Co się dzieje | Tabele |
|---|---|---|
| **Bronze** | surowe rekordy z API **bez zmian** (kolumna `payload` = oryginalny JSON) + źródło, dzień, plik, czas załadowania; tylko dopisywanie | `bronze.raw_records` |
| **Silver** | parsowanie JSON, typy danych, **ujednolicenie czasu do UTC** (PSE podaje koniec kwadransa → początek), **deduplikacja** (ostatni ingest wygrywa) | `silver.prices`, `generation_mix`, `system_load`, `unit_generation`, `weather_poznan` |
| **Gold** | tabela faktów co 15 min (ceny + miks + pogoda) i agregaty biznesowe | `gold.energy_15min`, `charging_windows`, `daily_best_window`, `karolin_daily` |

## 6. Optymalizacja

1. **Partycjonowanie:** bronze dzienne (ponowne ładowanie dnia = jedna partycja); silver i gold **miesięczne**, bo przy 96 wierszach dziennie partycje dzienne byłyby za małe.
2. **Klastrowanie:** bronze po `source`; `unit_generation` po `power_plant, resource_code` (zapytanie o EC Karolin czyta ułamek tabeli).
3. **Wymuszony filtr partycji** (`require_partition_filter`) na największej tabeli silver.
4. **Przetwarzanie przyrostowe:** watermark w `meta.watermarks` sprawia, że MERGE dotyka tylko dni z nowymi danymi zamiast przeliczać całą historię.
5. **Tanie wykrywanie zmian:** zapytanie o nowe dni czyta 2 małe kolumny bronze, bez dużej kolumny `payload`.
6. **Ładowanie batch** (load job, darmowe) zamiast streamingu (płatnego).
7. **Cloud Storage lifecycle:** pliki starsze niż 30 dni przechodzą do klasy Nearline.
8. **Pomiar na prezentację:** „bytes processed” przed i po (pełny skan vs. partycja + klaster, pełne przeliczenie vs. przyrostowe).

## 7. Automatyzacja

Potok działa w pełni bez udziału człowieka:

- **06:00** Cloud Scheduler pobiera wszystkie dane za wczoraj.
- **15:30** pobiera ceny i prognozę pogody na jutro.
- Każdy nowy plik w landing zone automatycznie trafia do bronze (Eventarc).
- Co 3 h scheduled query przetwarza nowe dane do silver i gold. Ponowienia są bezpieczne, bo potok jest idempotentny.
- **09:00** testy jakości danych (ASSERT). Błąd oznacza e-mail do zespołu.
- Historia (backfill) pobierana jest tą samą funkcją przez API, bez ręcznego wgrywania plików.

## 8. Testy jakości danych

Kompletność doby (96 kwadransów, 92/100 przy zmianie czasu), unikalność kluczy, zakresy wartości (**ujemne ceny są poprawne!**), świeżość danych, spójność (każdy dzień ma miks produkcji).

## 9. Wizualizacja (Looker Studio)

- Mapa cieplna: dzień tygodnia × godzina → średnia cena.
- Rekomendacja na jutro: najtańsze okno i oszczędność.
- Cena vs. udział OZE w czasie, dni z ujemnymi cenami.
- Pogoda w Poznaniu vs. cena; EC Karolin vs. temperatura.

## 10. Koszty

Szacunkowo **praktycznie 0 zł**. Dane w BigQuery to kilka GB, a zapytania w miesiącu są daleko poniżej darmowego 1 TB. Funkcje i Scheduler mieszczą się w darmowych limitach. Ustawiony budżet z alertami 50/90/100%. **Świadomie nie używamy** Cloud Composer ani Dataproc (stałe koszty klastra).

## 11. Harmonogram

| Termin | Zadanie |
|---|---|
| do 22.11.2026 | konto GCP, budżet, uprawnienia zespołu, wdrożenie infrastruktury, backfill historii |
| **26.11.2026** | konsultacja konspektu na dyżurze |
| do 13.12.2026 | warstwy silver i gold, testy jakości |
| do 10.01.2027 | dashboard, pomiary optymalizacji, wnioski biznesowe |
| do 20.01.2027 | prezentacja i próba obrony (opcjonalnie po angielsku: +0,5) |
| **22.01.2027, 20:00** | udostępnienie pliku prezentacji |
| **23.01.2027** | obrona projektu |

## 12. Ryzyka

| Ryzyko | Jak sobie radzimy |
|---|---|
| Niedostępność API PSE | ponowienia w funkcji i w Scheduler, możliwość ponownego pobrania dowolnego dnia |
| Zmiana formatu API | bronze przechowuje surowy JSON, więc da się przeliczyć silver bez ponownego pobierania |
| Przekroczenie budżetu | alerty budżetowe, brak usług z trwałymi kosztami |
| Zmiana czasu (92/100 kwadransów) | wszystko liczone w UTC, testy uwzględniają te dni |

## 13. Pytania do prowadzącej

1. Czy Eventarc (trigger funkcji) i Scheduled Queries w BigQuery liczą się jako osobne serwisy?
2. Czy backfill historii przez to samo API (jednorazowe uruchomienie skryptu) jest akceptowalny w kontekście pełnej automatyzacji?
