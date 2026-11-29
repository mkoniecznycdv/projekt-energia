-- bronze -> silver -> gold
-- scheduled query co 3h
-- liczy tylko dni w ktorych doszly nowe dane od ostatniego razu (watermark w meta.watermarks)
-- mozna odpalac ile razy sie chce, nic sie nie zduplikuje

-- 20 aut x 50 kWh = 1 MWh ladowania dziennie
DECLARE fleet_mwh FLOAT64 DEFAULT 1.0;

DECLARE wm TIMESTAMP;
DECLARE new_wm TIMESTAMP;
DECLARE dates ARRAY<DATE>;
DECLARE gold_dates ARRAY<DATE>;
DECLARE dmin DATE;
DECLARE dmax DATE;

SET wm = IFNULL(
  (SELECT MAX(last_ingested_at) FROM meta.watermarks WHERE layer = 'silver'),
  TIMESTAMP '1970-01-01'
);

-- 1. ktore dni maja nowe dane
-- czytamy tylko business_date i ingested_at (bez payload), wiec tanio
-- 2h zakladki na wypadek load joba ktory skonczyl sie w trakcie poprzedniego przebiegu
-- jak cos sie przeliczy 2 razy to nic nie szkodzi (MERGE)
SET (dates, new_wm) = (
  SELECT AS STRUCT ARRAY_AGG(DISTINCT business_date), MAX(ingested_at)
  FROM bronze.raw_records
  WHERE ingested_at > TIMESTAMP_SUB(wm, INTERVAL 2 HOUR)
);

IF new_wm IS NULL OR new_wm <= wm THEN
  SELECT 'Brak nowych danych w bronze - nic do zrobienia' AS info;
  RETURN;
END IF;

SET (dmin, dmax) = (SELECT AS STRUCT MIN(d), MAX(d) FROM UNNEST(dates) AS d);

-- doba w PL zaczyna sie o 22/23 UTC dnia poprzedniego, wiec nowa pogoda
-- z dnia D zmienia tez gold dla D+1
SET gold_dates = ARRAY(
  SELECT DISTINCT d FROM UNNEST(dates) AS x, UNNEST([x, DATE_ADD(x, INTERVAL 1 DAY)]) AS d
);

-- 2. SILVER
-- parsujemy jsona, typy, UTC, usuwamy duplikaty (zostaje ostatnio zaladowany)
-- uwaga: PSE w dtime_utc daje KONIEC kwadransa, dlatego -15 min
-- filtr BETWEEN dmin AND dmax zeby BQ czytal tylko potrzebne partycje bronze

-- ceny
MERGE silver.prices T
USING (
  WITH parsed AS (
    SELECT
      TIMESTAMP_SUB(TIMESTAMP(JSON_VALUE(payload, '$.dtime_utc')), INTERVAL 15 MINUTE) AS ts_utc,
      business_date,
      SAFE_CAST(JSON_VALUE(payload, '$.rce_pln') AS NUMERIC) AS price_pln_mwh,
      TIMESTAMP(JSON_VALUE(payload, '$.publication_ts_utc')) AS published_at,
      ingested_at
    FROM bronze.raw_records
    WHERE source = 'rce-pln'
      AND business_date BETWEEN dmin AND dmax
      AND business_date IN UNNEST(dates)
  )
  SELECT * FROM parsed WHERE TRUE
  QUALIFY ROW_NUMBER() OVER (PARTITION BY ts_utc ORDER BY ingested_at DESC) = 1
) S
ON T.ts_utc = S.ts_utc AND T.business_date BETWEEN dmin AND dmax
WHEN MATCHED THEN UPDATE SET
  price_pln_mwh = S.price_pln_mwh, published_at = S.published_at, ingested_at = S.ingested_at
WHEN NOT MATCHED THEN
  INSERT (ts_utc, business_date, price_pln_mwh, published_at, ingested_at)
  VALUES (S.ts_utc, S.business_date, S.price_pln_mwh, S.published_at, S.ingested_at);

-- miks produkcji
MERGE silver.generation_mix T
USING (
  WITH parsed AS (
    SELECT
      TIMESTAMP_SUB(TIMESTAMP(JSON_VALUE(payload, '$.dtime_utc')), INTERVAL 15 MINUTE) AS ts_utc,
      business_date,
      SAFE_CAST(JSON_VALUE(payload, '$.demand') AS NUMERIC) AS demand_mw,
      SAFE_CAST(JSON_VALUE(payload, '$.pv')     AS NUMERIC) AS pv_mw,
      SAFE_CAST(JSON_VALUE(payload, '$.wi')     AS NUMERIC) AS wind_mw,
      SAFE_CAST(JSON_VALUE(payload, '$.swm_p')  AS NUMERIC) AS exchange_parallel_mw,
      SAFE_CAST(JSON_VALUE(payload, '$.swm_np') AS NUMERIC) AS exchange_nonparallel_mw,
      ingested_at
    FROM bronze.raw_records
    WHERE source = 'his-wlk-cal'
      AND business_date BETWEEN dmin AND dmax
      AND business_date IN UNNEST(dates)
  )
  SELECT * FROM parsed WHERE TRUE
  QUALIFY ROW_NUMBER() OVER (PARTITION BY ts_utc ORDER BY ingested_at DESC) = 1
) S
ON T.ts_utc = S.ts_utc AND T.business_date BETWEEN dmin AND dmax
WHEN MATCHED THEN UPDATE SET
  demand_mw = S.demand_mw, pv_mw = S.pv_mw, wind_mw = S.wind_mw,
  exchange_parallel_mw = S.exchange_parallel_mw, exchange_nonparallel_mw = S.exchange_nonparallel_mw,
  ingested_at = S.ingested_at
WHEN NOT MATCHED THEN
  INSERT (ts_utc, business_date, demand_mw, pv_mw, wind_mw, exchange_parallel_mw, exchange_nonparallel_mw, ingested_at)
  VALUES (S.ts_utc, S.business_date, S.demand_mw, S.pv_mw, S.wind_mw, S.exchange_parallel_mw, S.exchange_nonparallel_mw, S.ingested_at);

-- zapotrzebowanie
MERGE silver.system_load T
USING (
  WITH parsed AS (
    SELECT
      TIMESTAMP_SUB(TIMESTAMP(JSON_VALUE(payload, '$.dtime_utc')), INTERVAL 15 MINUTE) AS ts_utc,
      business_date,
      SAFE_CAST(JSON_VALUE(payload, '$.load_fcst')   AS NUMERIC) AS load_forecast_mw,
      SAFE_CAST(JSON_VALUE(payload, '$.load_actual') AS NUMERIC) AS load_actual_mw,
      ingested_at
    FROM bronze.raw_records
    WHERE source = 'kse-load'
      AND business_date BETWEEN dmin AND dmax
      AND business_date IN UNNEST(dates)
  )
  SELECT * FROM parsed WHERE TRUE
  QUALIFY ROW_NUMBER() OVER (PARTITION BY ts_utc ORDER BY ingested_at DESC) = 1
) S
ON T.ts_utc = S.ts_utc AND T.business_date BETWEEN dmin AND dmax
WHEN MATCHED THEN UPDATE SET
  load_forecast_mw = S.load_forecast_mw, load_actual_mw = S.load_actual_mw, ingested_at = S.ingested_at
WHEN NOT MATCHED THEN
  INSERT (ts_utc, business_date, load_forecast_mw, load_actual_mw, ingested_at)
  VALUES (S.ts_utc, S.business_date, S.load_forecast_mw, S.load_actual_mw, S.ingested_at);

-- produkcja blokow (najwieksza)
MERGE silver.unit_generation T
USING (
  WITH parsed AS (
    SELECT
      TIMESTAMP_SUB(TIMESTAMP(JSON_VALUE(payload, '$.dtime_utc')), INTERVAL 15 MINUTE) AS ts_utc,
      business_date,
      JSON_VALUE(payload, '$.power_plant')    AS power_plant,
      JSON_VALUE(payload, '$.resource_code')  AS resource_code,
      JSON_VALUE(payload, '$.operating_mode') AS operating_mode,
      SAFE_CAST(JSON_VALUE(payload, '$.value') AS NUMERIC) AS power_mw,
      ingested_at
    FROM bronze.raw_records
    WHERE source = 'gen-jw'
      AND business_date BETWEEN dmin AND dmax
      AND business_date IN UNNEST(dates)
  )
  SELECT * FROM parsed
  WHERE power_plant IS NOT NULL AND resource_code IS NOT NULL AND operating_mode IS NOT NULL
  QUALIFY ROW_NUMBER() OVER (PARTITION BY ts_utc, resource_code, operating_mode ORDER BY ingested_at DESC) = 1
) S
ON T.ts_utc = S.ts_utc
  AND T.resource_code = S.resource_code
  AND T.operating_mode = S.operating_mode
  AND T.business_date BETWEEN dmin AND dmax  -- bez tego BQ nie pusci (require_partition_filter)
WHEN MATCHED THEN UPDATE SET
  power_plant = S.power_plant, power_mw = S.power_mw, ingested_at = S.ingested_at
WHEN NOT MATCHED THEN
  INSERT (ts_utc, business_date, power_plant, resource_code, operating_mode, power_mw, ingested_at)
  VALUES (S.ts_utc, S.business_date, S.power_plant, S.resource_code, S.operating_mode, S.power_mw, S.ingested_at);

-- pogoda Poznan (co godzine)
MERGE silver.weather_poznan T
USING (
  WITH parsed AS (
    SELECT
      PARSE_TIMESTAMP('%Y-%m-%dT%H:%M', JSON_VALUE(payload, '$.time'), 'UTC') AS ts_utc,
      business_date,
      SAFE_CAST(JSON_VALUE(payload, '$.temperature_2m')      AS FLOAT64) AS temperature_c,
      SAFE_CAST(JSON_VALUE(payload, '$.wind_speed_100m')     AS FLOAT64) AS wind_speed_100m_kmh,
      SAFE_CAST(JSON_VALUE(payload, '$.shortwave_radiation') AS FLOAT64) AS shortwave_radiation_wm2,
      SAFE_CAST(JSON_VALUE(payload, '$.cloud_cover')         AS FLOAT64) AS cloud_cover_pct,
      ingested_at
    FROM bronze.raw_records
    WHERE source = 'weather-poznan'
      AND business_date BETWEEN dmin AND dmax
      AND business_date IN UNNEST(dates)
  )
  SELECT * FROM parsed WHERE TRUE
  QUALIFY ROW_NUMBER() OVER (PARTITION BY ts_utc ORDER BY ingested_at DESC) = 1
) S
ON T.ts_utc = S.ts_utc AND T.business_date BETWEEN dmin AND dmax
WHEN MATCHED THEN UPDATE SET
  temperature_c = S.temperature_c, wind_speed_100m_kmh = S.wind_speed_100m_kmh,
  shortwave_radiation_wm2 = S.shortwave_radiation_wm2, cloud_cover_pct = S.cloud_cover_pct,
  ingested_at = S.ingested_at
WHEN NOT MATCHED THEN
  INSERT (ts_utc, business_date, temperature_c, wind_speed_100m_kmh, shortwave_radiation_wm2, cloud_cover_pct, ingested_at)
  VALUES (S.ts_utc, S.business_date, S.temperature_c, S.wind_speed_100m_kmh, S.shortwave_radiation_wm2, S.cloud_cover_pct, S.ingested_at);

-- 3. GOLD - tabela co 15 min, przeliczamy tylko zmienione dni
-- delete + insert w transakcji, zeby dashboard nie zobaczyl dziury w polowie
BEGIN TRANSACTION;

DELETE FROM gold.energy_15min
WHERE business_date BETWEEN dmin AND DATE_ADD(dmax, INTERVAL 1 DAY)
  AND business_date IN UNNEST(gold_dates);

INSERT INTO gold.energy_15min (
  ts_utc, ts_local, business_date, hour_local, dow_iso,
  price_pln_mwh, demand_mw, pv_mw, wind_mw, oze_share,
  load_forecast_mw, load_actual_mw,
  temperature_c, wind_speed_100m_kmh, shortwave_radiation_wm2, cloud_cover_pct
)
SELECT
  p.ts_utc,
  DATETIME(p.ts_utc, 'Europe/Warsaw'),
  p.business_date,
  EXTRACT(HOUR FROM DATETIME(p.ts_utc, 'Europe/Warsaw')),
  MOD(EXTRACT(DAYOFWEEK FROM p.business_date) + 5, 7) + 1,  -- w BQ 1 = niedziela, przerabiamy na 1 = poniedzialek
  p.price_pln_mwh,
  m.demand_mw,
  m.pv_mw,
  m.wind_mw,
  CAST(SAFE_DIVIDE(m.pv_mw + m.wind_mw, m.demand_mw) AS FLOAT64),
  l.load_forecast_mw,
  l.load_actual_mw,
  w.temperature_c,
  w.wind_speed_100m_kmh,
  w.shortwave_radiation_wm2,
  w.cloud_cover_pct
FROM silver.prices AS p  -- od cen bo one sa tez na jutro
LEFT JOIN silver.generation_mix AS m
  ON m.ts_utc = p.ts_utc
  AND m.business_date BETWEEN dmin AND DATE_ADD(dmax, INTERVAL 1 DAY)
LEFT JOIN silver.system_load AS l
  ON l.ts_utc = p.ts_utc
  AND l.business_date BETWEEN dmin AND DATE_ADD(dmax, INTERVAL 1 DAY)
LEFT JOIN silver.weather_poznan AS w
  ON w.ts_utc = TIMESTAMP_TRUNC(p.ts_utc, HOUR)
  AND w.business_date BETWEEN DATE_SUB(dmin, INTERVAL 1 DAY) AND DATE_ADD(dmax, INTERVAL 1 DAY)
WHERE p.business_date BETWEEN dmin AND DATE_ADD(dmax, INTERVAL 1 DAY)
  AND p.business_date IN UNNEST(gold_dates);

COMMIT TRANSACTION;

-- 4. GOLD agregaty - sa male wiec po prostu przebudowujemy cale

-- heatmapa dzien tygodnia x godzina, ostatnie 90 dni
CREATE OR REPLACE TABLE gold.charging_windows
OPTIONS (description = 'srednia cena i udzial OZE wg dnia tygodnia i godziny, 90 dni') AS
SELECT
  dow_iso,
  ['Poniedziałek', 'Wtorek', 'Środa', 'Czwartek', 'Piątek', 'Sobota', 'Niedziela'][OFFSET(dow_iso - 1)] AS day_name,
  hour_local,
  ROUND(AVG(price_pln_mwh), 2) AS avg_price_pln_mwh,
  ROUND(AVG(oze_share), 3) AS avg_oze_share,
  COUNT(*) AS quarters,
  RANK() OVER (PARTITION BY dow_iso ORDER BY AVG(price_pln_mwh)) AS price_rank_in_day
FROM gold.energy_15min
WHERE business_date BETWEEN DATE_SUB(CURRENT_DATE('Europe/Warsaw'), INTERVAL 90 DAY)
                        AND CURRENT_DATE('Europe/Warsaw')
GROUP BY dow_iso, hour_local;

-- najtansze okno 4h na kazdy dzien (tez na jutro bo ceny sa dzien wczesniej)
-- porownanie z ladowaniem od 17:00
CREATE OR REPLACE TABLE gold.daily_best_window
PARTITION BY DATE_TRUNC(business_date, MONTH)
OPTIONS (description = 'najtansze okno 4h vs ladowanie od 17:00') AS
WITH windows AS (
  SELECT
    business_date,
    ts_local AS window_start,
    AVG(price_pln_mwh) OVER w AS avg_price,
    AVG(oze_share) OVER w AS avg_oze_share,
    COUNT(*) OVER w AS quarters
  FROM gold.energy_15min
  WINDOW w AS (PARTITION BY business_date ORDER BY ts_utc ROWS BETWEEN CURRENT ROW AND 15 FOLLOWING)
),
full_windows AS (
  SELECT * FROM windows WHERE quarters = 16  -- 16 kwadransow = 4h, odrzucamy niepelne pod koniec dnia
),
best AS (
  SELECT
    business_date,
    ARRAY_AGG(STRUCT(window_start, avg_price, avg_oze_share) ORDER BY avg_price LIMIT 1)[OFFSET(0)] AS b
  FROM full_windows
  GROUP BY business_date
),
evening AS (
  SELECT business_date, avg_price, avg_oze_share
  FROM full_windows
  WHERE EXTRACT(TIME FROM window_start) = TIME '17:00:00'
)
SELECT
  best.business_date,
  best.business_date > CURRENT_DATE('Europe/Warsaw') AS is_tomorrow,
  best.b.window_start AS best_window_start,
  DATETIME_ADD(best.b.window_start, INTERVAL 4 HOUR) AS best_window_end,
  ROUND(best.b.avg_price, 2) AS best_avg_price_pln_mwh,
  ROUND(best.b.avg_oze_share, 3) AS best_oze_share,
  ROUND(evening.avg_price, 2) AS evening_avg_price_pln_mwh,
  ROUND(evening.avg_oze_share, 3) AS evening_oze_share,
  ROUND(CAST(evening.avg_price - best.b.avg_price AS FLOAT64) * fleet_mwh, 2) AS fleet_savings_pln
FROM best
LEFT JOIN evening USING (business_date);

-- EC Karolin vs temperatura w Poznaniu
CREATE OR REPLACE TABLE gold.karolin_daily
OPTIONS (description = 'produkcja EC Karolin dziennie vs srednia temp w Poznaniu') AS
WITH karolin AS (
  SELECT
    business_date,
    SUM(power_mw) * 0.25 AS karolin_mwh,  -- MW w kwadransie * 0.25h = MWh
    COUNT(DISTINCT resource_code) AS units_running
  FROM silver.unit_generation
  WHERE business_date >= DATE '2024-06-01'  -- wymagany filtr partycji
    AND power_plant = 'Karolin 2'
    AND operating_mode = 'Generacja'
  GROUP BY business_date
),
temperature AS (
  SELECT DATE(ts_utc, 'Europe/Warsaw') AS business_date, AVG(temperature_c) AS avg_temp_c
  FROM silver.weather_poznan
  GROUP BY 1
)
SELECT
  k.business_date,
  ROUND(k.karolin_mwh, 1) AS karolin_mwh,
  k.units_running,
  ROUND(t.avg_temp_c, 1) AS avg_temp_poznan_c
FROM karolin AS k
LEFT JOIN temperature AS t USING (business_date);

-- 5. watermark na samym koncu - jak cos wyzej padnie to nastepny przebieg zrobi to jeszcze raz
MERGE meta.watermarks T
USING (SELECT 'silver' AS layer, GREATEST(new_wm, wm) AS last_ingested_at) S
ON T.layer = S.layer
WHEN MATCHED THEN UPDATE SET last_ingested_at = S.last_ingested_at, updated_at = CURRENT_TIMESTAMP()
WHEN NOT MATCHED THEN
  INSERT (layer, last_ingested_at, updated_at) VALUES (S.layer, S.last_ingested_at, CURRENT_TIMESTAMP());
