# Podział pracy: 4 osoby

| Osoba | Rola | W skrócie |
|---|---|---|
| **Osoba 1** | Admin / Cloud Engineer | projekt GCP, budżet, uprawnienia, bucket, Cloud Scheduler, monitoring, koszty |
| **Osoba 2** | Data Engineer: pozyskanie danych | API, funkcje Cloud Run, landing zone, warstwa bronze, backfill historii |
| **Osoba 3** | Data Engineer: BigQuery | tabele, warstwy silver i gold, scheduled queries, **optymalizacja** |
| **Osoba 4** | PM + analityk/tester | kontakt z prowadzącą, konspekt, testy jakości, dashboard, wnioski, prezentacja |

> ⚠️ **Wymóg z zajęć: projekt zespołowy, min. 5 osób.** Was jest 4, więc Osoba 4 musi to **od razu** uzgodnić z prowadzącą (krok 4.1).

## Zasady pracy w zespole

- **Jeden projekt GCP** (zakłada go Osoba 1 ze swojego darmowego okresu próbnego), a pozostali dostają do niego dostęp.
- **Jedno repo na GitHubie.** Każdy pracuje na swojej gałęzi i wrzuca zmiany przez Pull Request. Historia commitów i PR-ów jest najlepszym dowodem pracy zespołowej.
- **Każdy sam wykonuje swoje kroki wdrożenia** ze swojego konta, więc w logach GCP widać, kto co zrobił.
- **Każdy musi rozumieć swój kod.** Na obronie pokazujecie fragmenty kodu z omówieniem i odpowiadacie na pytania słuchaczy. Pod każdą rolą jest lista pytań, które mogą paść.
- **Każdy dokłada własne rozszerzenie** (opisane przy roli), żeby projekt nie był tylko uruchomionym gotowcem.

## Kolejność (kto na kogo czeka)

```
Osoba 1: projekt + budżet + dostęp + API + IAM + bucket
   │
   ├──▶ Osoba 3: tabele w BigQuery
   │       │
   │       └──▶ Osoba 2: funkcje + test + backfill historii
   │               │
   │               ├──▶ Osoba 1: Cloud Scheduler (automatyzacja)
   │               └──▶ Osoba 3: pipeline silver/gold + scheduled queries
   │                       │
   │                       └──▶ Osoba 4: testy jakości + dashboard + wnioski
   │
   └──▶ Osoba 4: od pierwszego dnia: mail do prowadzącej, konspekt, organizacja
```

---

## 👤 Osoba 1: Admin / Cloud Engineer

**Odpowiadasz za:** środowisko GCP, bezpieczeństwo, koszty i automatyzację (harmonogram).

### Kroki

**1.1 Konto i okres próbny**
1. Załóż prywatne konto Gmail (spoza domeny CDV), które **nigdy nie korzystało** z okresu próbnego GCP.
2. Wejdź na https://console.cloud.google.com i aktywuj **Free Trial** (300 USD na 90 dni; wymaga karty płatniczej).

**1.2 Projekt**
1. Na górnym pasku kliknij wybór projektu → **New Project**, nazwa np. `energia-cdv`.
2. Zapisz **Project ID** (może mieć doklejone cyfry, np. `energia-cdv-123456`) i wyślij go zespołowi.

**1.3 Budżet i alerty (zrób to ZANIM cokolwiek wdrożycie)**
1. Menu → **Billing → Budgets & alerts → Create budget**.
2. Kwota: np. **50 USD**. Progi alertów: **50%, 90%, 100%**.
3. W powiadomieniach dodaj maile całego zespołu.
4. Zrób zrzut ekranu do prezentacji.

**1.4 Dostęp dla zespołu**
1. Menu → **IAM & Admin → IAM → Grant access**.
2. Wpisz Gmaile Osób 2, 3 i 4 i nadaj rolę **Editor**. Wystarczy ona do wszystkich ich kroków, a zarządzanie uprawnieniami zostaje tylko u Ciebie.

**1.5 Repozytorium**
1. Zaakceptuj zaproszenie do repo od Osoby 3.
2. Wrzuć `infra/deploy.sh` i `infra/lifecycle.json` przez PR na gałęzi `feature/infra` (instrukcja w `GITHUB.md`).
3. Po merge Twojego PR reszta może wdrażać, więc zrób to jako pierwsze.

**1.6 Infrastruktura bazowa**
1. W konsoli GCP otwórz **Cloud Shell** (ikona `>_` w prawym górnym rogu).
2. Uruchom:
   ```bash
   git clone <adres-repo> && cd projekt-energia
   PROJECT_ID=<project-id> ./infra/deploy.sh apis iam bucket
   ```
3. Sprawdź w konsoli:
   - **IAM**: jest konto `energy-pipeline@...` z rolami BigQuery Data Editor, BigQuery Job User, Eventarc Event Receiver i Cloud Run Invoker.
   - **Cloud Storage → Buckets**: jest bucket `<project-id>-energy-landing`, a w zakładce *Lifecycle* reguła „po 30 dniach → Nearline”.
4. Napisz zespołowi, że Osoba 3 może zaczynać.

**1.7 Automatyzacja (gdy Osoba 2 wdroży funkcje)**
1. Uruchom:
   ```bash
   PROJECT_ID=<project-id> ./infra/deploy.sh scheduler
   ```
2. Sprawdź w **Cloud Scheduler**, że są 2 zadania: `energy-ingest-yesterday` (06:00) i `energy-ingest-tomorrow` (15:30).
3. Test: przy zadaniu kliknij **Force run**. Po minucie w buckecie powinny być nowe pliki w `landing/...`, a status zadania powinien być *Success*.

**1.8 Monitoring (Twoje rozszerzenie)**
1. Menu → **Logging → Logs Explorer**, zapytanie:
   ```
   resource.type="cloud_run_revision" severity>=ERROR
   ```
2. Kliknij **Create alert** i ustaw powiadomienie mailowe dla zespołu przy błędzie funkcji.
3. Raz w tygodniu zrób zrzut z **Billing → Reports**, żeby na obronie pokazać realny koszt projektu.

### Twoje slajdy na obronie
Architektura (schemat serwisów), bezpieczeństwo (konto serwisowe, brak publicznego dostępu do funkcji), automatyzacja (harmonogram), koszty i budżet.

### Pytania, które mogą paść
- Po co osobne konto serwisowe, zamiast uruchamiać wszystko jako Twój użytkownik?
- Dlaczego region `europe-central2`?
- Dlaczego nie Cloud Composer? (stały koszt środowiska; Scheduler i scheduled queries wystarczają)
- Ile kosztował projekt i co by się stało po przekroczeniu budżetu?

---

## 👤 Osoba 2: Data Engineer (pozyskanie danych)

**Odpowiadasz za:** drogę danych od API do warstwy bronze.

### Kroki

**2.1 Start**
1. Zaakceptuj zaproszenia do projektu GCP i do repo.
2. W Cloud Shell sklonuj repo i utwórz gałąź:
   ```bash
   git clone <adres-repo> && cd projekt-energia && git checkout -b ingest
   ```

**2.2 Poznaj API (zanim dotkniesz kodu)**
1. Otwórz w przeglądarce:
   `https://api.raporty.pse.pl/api/rce-pln?$filter=business_date eq '2026-11-13'`
   Zwróć uwagę na pola `dtime`, `dtime_utc` i `rce_pln`.
2. Uruchom pobieranie lokalnie:
   ```bash
   cd functions/ingest && python3 sources.py 2026-11-13
   ```
3. Zrozum, **dlaczego** `gen-jw` zwraca ponad 10 tys. rekordów, skoro API oddaje maks. 1000 na stronę. Odpowiedź: stronicowanie przez `nextLink` w `fetch_pse()`.

**2.3 Przeczytaj i zrozum kod**
- `functions/ingest/main.py`: parametry `date`, `date_offset`, `sources`; ścieżka pliku w landing zone; kiedy zwraca 500.
- `functions/load_bronze/main.py`: co uruchamia funkcję (Eventarc), dlaczego load job, a nie streaming, dlaczego duplikaty są tu dopuszczalne.

**2.4 Wdrożenie funkcji (gdy Osoba 3 utworzy tabele)**
1. Uruchom:
   ```bash
   PROJECT_ID=<project-id> ./infra/deploy.sh functions
   ```
2. Pierwsze wdrożenie trwa kilka minut. Jeśli wyskoczy błąd uprawnień Cloud Build, daj znać Osobie 1 (krok `iam`).

**2.5 Test ręczny**
1. Wywołaj funkcję:
   ```bash
   URL=$(gcloud functions describe energy-ingest --gen2 --region=europe-central2 --format='value(serviceConfig.uri)')
   curl -X POST -H "Authorization: Bearer $(gcloud auth print-identity-token)" \
     -H "Content-Type: application/json" -d '{"date": "2026-11-13"}' "$URL"
   ```
2. Sprawdź w **Cloud Storage**, że w `landing/` jest 5 folderów (po jednym na źródło).
3. Sprawdź w **BigQuery**:
   ```sql
   SELECT source, business_date, COUNT(*) AS n
   FROM bronze.raw_records GROUP BY 1, 2 ORDER BY 2 DESC, 1;
   ```
   Oczekiwane: 96 dla PSE, ~10 tys. dla `gen-jw`, 24 dla pogody.
4. Logi: **Cloud Run → energy-load-bronze → Logs**.

**2.6 Backfill historii**
1. Najpierw krótki test:
   ```bash
   PROJECT_ID=<project-id> ./infra/backfill.sh 2026-11-01 2026-11-13
   ```
2. Jeśli wszystko gra, pobierz całość. Trwa to 1–2 h, a Cloud Shell się rozłącza, więc uruchom w tle:
   ```bash
   PROJECT_ID=<project-id> nohup ./infra/backfill.sh 2024-06-14 > backfill.out 2>&1 &
   tail -f backfill.out
   ```
3. Dni z błędami (`grep '"errors": {"' backfill_*.log`) uruchom ponownie z konkretną datą.

**2.7 Twoje rozszerzenie**
Dodaj w `ingest` **walidację kompletności**: jeśli dla PSE przyszło mniej niż 92 rekordy, zapisz ostrzeżenie w logach (`print` z `"severity": "WARNING"` w JSON). Wrzuć przez PR.

### Twoje slajdy na obronie
Dane źródłowe (API PSE, Open-Meteo, wolumen, historia), landing zone i bronze, fragment kodu: stronicowanie w `sources.py` i ładowanie w `load_bronze`.

### Pytania, które mogą paść
- Co się stanie, gdy API PSE nie odpowiada? (ponowienia w kodzie i w Schedulerze, 500 → retry)
- Co, jeśli ten sam plik wpadnie dwa razy? (duplikaty w bronze, deduplikacja w silver)
- Dlaczego load job, a nie streaming? (batch w BigQuery jest darmowy)
- Dlaczego bronze trzyma surowy JSON jako tekst?

---

## 👤 Osoba 3: Data Engineer (BigQuery: silver, gold, optymalizacja)

**Odpowiadasz za:** architekturę medalionową i optymalizację. To dwa **obowiązkowe** punkty oceny.

### Kroki

**3.1 Start: zakładasz repo**
1. Załóż repo na GitHubie, wrzuć `.gitignore`, dodaj resztę jako *collaborators* i ustaw ochronę `main`. Wszystko jest w `GITHUB.md`, etap 1.
2. Zaakceptuj zaproszenie do projektu GCP.
3. W Cloud Shell:
   ```bash
   git clone <adres-repo> && cd projekt-energia && git checkout -b feature/bigquery-tabele
   ```

**3.2 Tabele (gdy Osoba 1 skończy krok 1.6)**
1. Uruchom:
   ```bash
   PROJECT_ID=<project-id> ./infra/deploy.sh bigquery
   ```
2. W **BigQuery Studio** sprawdź datasety `bronze`, `silver`, `gold`, `meta`. Przy tabelach w zakładce *Details* widać partycjonowanie i klastrowanie.
3. Napisz Osobie 2, że może wdrażać funkcje.

**3.3 Zrozum `sql/pipeline.sql`**, bo to serce projektu:
- **Watermark** (`meta.watermarks`): skąd wiadomo, które dni przeliczyć.
- **MERGE**: dlaczego nie zwykły INSERT.
- **Deduplikacja** `ROW_NUMBER() ... ORDER BY ingested_at DESC`.
- **`dtime_utc` minus 15 min**: PSE podaje koniec kwadransa.

**3.4 Pierwsze uruchomienie (gdy w bronze są dane)**
1. Wklej całe `pipeline.sql` do edytora BigQuery i kliknij **Run**.
2. Sprawdź wynik:
   ```sql
   SELECT * FROM gold.daily_best_window ORDER BY business_date DESC LIMIT 10;
   SELECT * FROM gold.charging_windows ORDER BY dow_iso, hour_local;
   ```
3. Uruchom `pipeline.sql` **drugi raz**. Powinien zwrócić „Brak nowych danych”, co dowodzi przetwarzania przyrostowego. Zrób zrzut na slajd.

**3.5 Automatyzacja w BigQuery**
1. Uruchom:
   ```bash
   PROJECT_ID=<project-id> ./infra/deploy.sh queries
   ```
2. W **BigQuery → Scheduled queries** powinny być `energy-pipeline` (co 3 h) i `energy-data-quality`. Przy pierwszym kliknij **Run now** i sprawdź historię przebiegów.

**3.6 Pomiary optymalizacji (najważniejszy materiał na obronę)**
Do każdej pary zapytań zapisz **Bytes processed** z zakładki *Job information* i zrób tabelkę „przed / po”.
1. **Bronze (surowy JSON) vs. silver (partycje + klaster):**
   ```sql
   -- PRZED: pełny skan surowego JSON-a
   SELECT JSON_VALUE(payload, '$.power_plant') AS plant,
          SUM(SAFE_CAST(JSON_VALUE(payload, '$.value') AS NUMERIC)) * 0.25 AS mwh
   FROM bronze.raw_records
   WHERE source = 'gen-jw' AND JSON_VALUE(payload, '$.power_plant') = 'Karolin 2'
   GROUP BY 1;

   -- PO: silver, filtr partycji + klaster
   SELECT power_plant, SUM(power_mw) * 0.25 AS mwh
   FROM silver.unit_generation
   WHERE business_date >= '2026-10-01' AND power_plant = 'Karolin 2'
   GROUP BY 1;
   ```
2. **Tabela bez partycji vs. z partycjami:**
   ```sql
   CREATE TABLE silver.tmp_no_partition AS
   SELECT * FROM silver.unit_generation WHERE business_date >= '2024-01-01';
   ```
   Uruchom to samo zapytanie z `WHERE business_date >= '2026-10-01'` na obu tabelach, porównaj wyniki, a potem usuń `tmp_no_partition`.
3. **Pełne przeliczenie vs. przyrostowe:** w historii jobów (*Personal history*) porównaj bajty pierwszego przebiegu `pipeline.sql` (cała historia) i kolejnego, codziennego.

**3.7 Twoje rozszerzenie**
Zrób jedno z dwóch:
- Rozszyfruj z opisu raportów PSE pozostałe pola `his-wlk-cal` (`jg`, `jgw1`, `jnwrb`…) i dodaj je do `silver.generation_mix`.
- Dodaj tabelę gold z najtańszym oknem **tylko w godzinach postoju floty** (np. 18:00–06:00). Uwaga: takie okno przechodzi przez północ.

Wrzuć przez PR.

### Twoje slajdy na obronie
Architektura medalionowa (co robi każda warstwa), partycjonowanie i klastrowanie, MERGE przyrostowy, **tabela z pomiarami bajtów**, fragment kodu MERGE z omówieniem.

### Pytania, które mogą paść
- Dlaczego partycje miesięczne, a nie dzienne?
- Co to jest watermark i co się stanie, jeśli przebieg się wywali w połowie?
- Dlaczego wszystko jest w UTC? (zmiana czasu: doba ma wtedy 92 albo 100 kwadransów)
- Czym różni się partycjonowanie od klastrowania?

---

## 👤 Osoba 4: PM + analityk / tester

**Odpowiadasz za:** problem biznesowy, jakość danych, wyniki, prezentację i organizację.

### Kroki

**4.1 Od razu: kontakt z prowadzącą**
1. Napisz maila **ze skrzynki CDV**, w tytule podaj **numer grupy i numer albumu** (tak każe regulamin zajęć).
2. Treść: zespół liczy 4 osoby, a wymagane jest min. 5. Zapytaj, czy możecie realizować projekt w tym składzie, i podaj skład oraz role.
3. Dołącz konspekt i 2 pytania z jego ostatniej sekcji.

**4.2 Konspekt i konsultacja**
1. Uzupełnij `KONSPEKT.md` (imiona i nazwiska w tabeli ról) i wyślij go zespołowi do akceptacji.
2. **26.11.2026, 18:15–19:00**: dyżur online z konsultacją konspektu (link w materiałach z zajęć). Zanotuj uwagi prowadzącej i zamień je na zadania.

**4.3 Organizacja**
1. Na GitHubie (zakładka **Issues**) załóż zadanie dla każdego kroku z tego pliku i przypisz osoby.
2. Raz w tygodniu krótki status: co zrobione, co blokuje, kto na kogo czeka (patrz „Kolejność”).

**4.4 Testy jakości danych (gdy Osoba 3 uruchomi pipeline)**
1. Przeczytaj `sql/data_quality.sql` i zrozum, co sprawdza każdy ASSERT.
2. Wklej plik do BigQuery i uruchom ręcznie. Powinno wyjść „Wszystkie testy jakości OK”.
3. Celowo zepsuj test (np. zmień zakres temperatury na `BETWEEN 100 AND 200`), uruchom i zrób zrzut błędu na slajd, a potem przywróć oryginał.
4. **BigQuery → Scheduled queries → energy-data-quality → Edit**: zaznacz *Send email notifications*.
5. **Twoje rozszerzenie:** dopisz co najmniej 2 własne testy, np. prognoza zapotrzebowania nie różni się od wykonania o więcej niż 20%, albo EC Karolin ma dane za każdy dzień. Zrób PR.

**4.5 Dashboard w Looker Studio**
1. Wejdź na https://lookerstudio.google.com → **Create → Report → BigQuery** → projekt → dataset `gold`.
2. Zrób strony:
   - **Rekomendacja na jutro**: karty wyników z `daily_best_window` (filtr `is_tomorrow = true`): godziny okna, cena, oszczędność.
   - **Kiedy ładować**: tabela przestawna z `charging_windows` (wiersze `day_name`, kolumny `hour_local`, wartość `avg_price_pln_mwh`) z kolorowaniem heatmapy.
   - **Cena vs. OZE**: wykres liniowy z `energy_15min` (`price_pln_mwh` i `oze_share` w czasie) z filtrem zakresu dat.
   - **Poznań**: wykres punktowy z `karolin_daily` (`avg_temp_poznan_c` vs. `karolin_mwh`).
3. Udostępnij raport zespołowi.

**4.6 Wnioski biznesowe**
1. Policz liczby do prezentacji:
   ```sql
   SELECT ROUND(AVG(fleet_savings_pln), 2)       AS oszczednosc_dzien_pln,
          ROUND(AVG(fleet_savings_pln) * 365, 0) AS oszczednosc_rok_pln,
          ROUND(AVG(best_oze_share - evening_oze_share), 3) AS wiecej_oze
   FROM gold.daily_best_window WHERE NOT is_tomorrow;

   SELECT COUNT(DISTINCT business_date) AS dni_z_ujemna_cena
   FROM gold.energy_15min WHERE price_pln_mwh < 0;
   ```
2. Sformułuj 3–4 wnioski dla „klienta”, np. o której ładować, ile to daje rocznie i co z weekendami.

**4.7 Prezentacja**
1. Załóż wspólny plik prezentacji (np. Google Slides). Każdy robi **swoje** slajdy (patrz sekcje ról), a Ty ich pilnujesz i składasz całość.
2. Struktura wymagana przez prowadzącą: skład i role → cel biznesowy → dane źródłowe → architektura (min. 3 serwisy) → przykładowe przepływy z kodem → wyniki → pytania.
3. Do **20.01** zróbcie próbę generalną. Rozważcie wersję po angielsku: **+0,5 oceny**.
4. **22.01.2027 do 20:00**: udostępnij plik prezentacji prowadzącej.

### Twoje slajdy na obronie
Skład i role, problem biznesowy, dashboard na żywo, wnioski, testy jakości danych.

### Pytania, które mogą paść
- Jaki konkretnie problem biznesowy rozwiązuje projekt i dla kogo?
- Ile realnie oszczędza firma i jak to policzyliście?
- Skąd wiecie, że dane są poprawne?
- Dlaczego ujemne ceny nie są błędem? (nadmiar energii z OZE)

---

## Harmonogram

| Kiedy | Osoba 1 | Osoba 2 | Osoba 3 | Osoba 4 |
|---|---|---|---|---|
| do 17.11 | 1.1–1.6 | 2.1–2.3 | 3.1 | **4.1**, 4.2 |
| do 22.11 | 1.7 | 2.4–2.6 | 3.2–3.5 | 4.3 |
| **26.11** | | | | konsultacja konspektu |
| do 13.12 | 1.8 | 2.7 | 3.6 | 4.4 |
| do 10.01 | slajdy | slajdy | 3.7, slajdy | 4.5, 4.6 |
| do 20.01 | próba | próba | próba | 4.7 |
| **22.01, 20:00** | | | | udostępnienie prezentacji |
| **23.01** | obrona | obrona | obrona | obrona |
