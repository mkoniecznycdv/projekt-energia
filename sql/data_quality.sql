-- testy jakosci danych
-- scheduled query codziennie rano, jak ASSERT nie przejdzie to caly job failuje
-- i przychodzi mail (trzeba zaznaczyc "Send email notifications" w konsoli)
DECLARE today DATE DEFAULT CURRENT_DATE('Europe/Warsaw');
DECLARE since DATE DEFAULT DATE_SUB(today, INTERVAL 7 DAY);

-- czy doba jest pelna: 96 kwadransow (92 albo 100 jak jest zmiana czasu)
ASSERT NOT EXISTS (
  SELECT business_date
  FROM silver.prices
  WHERE business_date BETWEEN since AND today
  GROUP BY business_date
  HAVING COUNT(*) NOT IN (92, 96, 100)
) AS 'silver.prices: niekompletna doba (oczekiwano 96 kwadransów)';

ASSERT NOT EXISTS (
  SELECT business_date
  FROM silver.generation_mix
  WHERE business_date BETWEEN since AND DATE_SUB(today, INTERVAL 1 DAY)
  GROUP BY business_date
  HAVING COUNT(*) NOT IN (92, 96, 100)
) AS 'silver.generation_mix: niekompletna doba';

-- duplikaty (czy deduplikacja w silver dziala)
ASSERT NOT EXISTS (
  SELECT ts_utc FROM silver.prices
  WHERE business_date >= since
  GROUP BY ts_utc HAVING COUNT(*) > 1
) AS 'silver.prices: zduplikowane kwadranse';

ASSERT NOT EXISTS (
  SELECT 1 FROM silver.unit_generation
  WHERE business_date >= since
  GROUP BY ts_utc, resource_code, operating_mode HAVING COUNT(*) > 1
) AS 'silver.unit_generation: zduplikowane rekordy bloków';

-- zakresy wartosci
-- ujemne ceny sa normalne (za duzo OZE np. w sloneczny weekend), to nie blad
ASSERT NOT EXISTS (
  SELECT 1 FROM silver.prices
  WHERE business_date >= since
    AND (price_pln_mwh IS NULL OR price_pln_mwh NOT BETWEEN -5000 AND 5000)
) AS 'silver.prices: brak ceny albo cena poza zakresem';

ASSERT NOT EXISTS (
  SELECT 1 FROM gold.energy_15min
  WHERE business_date >= since AND (oze_share < 0 OR oze_share > 1.5)
) AS 'gold.energy_15min: nierealny udział OZE';

ASSERT NOT EXISTS (
  SELECT 1 FROM silver.weather_poznan
  WHERE business_date >= since AND temperature_c NOT BETWEEN -40 AND 45
) AS 'silver.weather_poznan: nierealna temperatura';

-- czy sa ceny na dzisiaj
ASSERT (
  SELECT MAX(business_date) FROM gold.energy_15min WHERE business_date >= since
) >= today AS 'gold.energy_15min: brak cen na dzisiaj - sprawdź funkcję ingest';

-- czy kazdy skonczony dzien ma miks produkcji
ASSERT NOT EXISTS (
  SELECT 1 FROM gold.energy_15min
  WHERE business_date BETWEEN since AND DATE_SUB(today, INTERVAL 1 DAY)
    AND demand_mw IS NULL
) AS 'gold.energy_15min: brak miksu produkcji dla zakończonego dnia';

SELECT 'Wszystkie testy jakości OK' AS result;
