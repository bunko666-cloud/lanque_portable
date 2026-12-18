SET statement_timeout = '60s';
SET temp_file_limit = '1GB';
\pset footer off
SELECT y,
  lanque_tw_holidays(y) = lanque_portable.lanque_tw_holidays(y) AS holidays_same,
  lanque_tw_makeup_days(y) = lanque_portable.lanque_tw_makeup_days(y) AS makeup_same,
  cardinality(lanque_tw_holidays(y)) AS n_holidays, cardinality(lanque_tw_makeup_days(y)) AS n_makeup
FROM generate_series(2020, 2032) y ORDER BY y;
SELECT count(*) AS years_checked,
  count(*) FILTER (WHERE lanque_tw_holidays(y) = lanque_portable.lanque_tw_holidays(y) AND lanque_tw_makeup_days(y) = lanque_portable.lanque_tw_makeup_days(y)) AS years_identical
FROM generate_series(-5000, 5000) y;
