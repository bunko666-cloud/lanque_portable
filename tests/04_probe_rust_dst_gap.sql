SET statement_timeout = '60s';
SET temp_file_limit = '1GB';
SET TimeZone='UTC';
select 'add_from_before_gap' k, lanque_sla_add_minutes('2026-03-08 06:00+00', 90, '02:30','06:00','00:00','00:00', makeup_days => '{2026-03-08}', tz_name=>'America/New_York') a,
  lanque_sla_add_minutes('2026-03-08 06:00+00', 150, '02:30','06:00','00:00','00:00', makeup_days => '{2026-03-08}', tz_name=>'America/New_York') b,
  lanque_sla_minutes('2026-03-08 05:00+00', '2026-03-08 11:00+00', '02:30','06:00','00:00','00:00', makeup_days => '{2026-03-08}', tz_name=>'America/New_York') m;
select 'iw_gap' k, t, lanque_is_working_time(t, '02:00','02:45','00:00','00:00', makeup_days => '{2026-03-08}', tz_name=>'America/New_York') from unnest(ARRAY['2026-03-08 06:30+00','2026-03-08 07:00+00','2026-03-08 07:30+00']::timestamptz[]) t;
select n, lanque_sla_minutes('2026-03-06 20:00+00', '2026-03-09 20:00+00', tz_name => n) from unnest(ARRAY['US/Eastern','America/Argentina/Buenos_Aires','GMT0','Etc/GMT+5','Asia/Calcutta','Factory','PST8PDT','Japan','UTC']) n;
