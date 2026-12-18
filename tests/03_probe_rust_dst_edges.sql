SET statement_timeout = '60s';
SET temp_file_limit = '1GB';
SET TimeZone='UTC';
\set mk makeup_days=>ARRAY['2026-03-08','2026-11-01','2026-04-05','2026-10-04']::date[]
select 'gap_night' k, lanque_sla_minutes('2026-03-08 00:00 America/New_York', '2026-03-08 06:00 America/New_York', '00:00','06:00','00:00','00:00', makeup_days => '{2026-03-08,2026-11-01,2026-04-05,2026-10-04}'::date[], tz_name=>'America/New_York') m,
  lanque_sla_add_minutes('2026-03-08 00:00 America/New_York', 200, '00:00','06:00','00:00','00:00', makeup_days => '{2026-03-08,2026-11-01,2026-04-05,2026-10-04}'::date[], tz_name=>'America/New_York') a,
  lanque_is_working_time('2026-03-08 02:30 America/New_York', '00:00','06:00','00:00','00:00', makeup_days => '{2026-03-08,2026-11-01,2026-04-05,2026-10-04}'::date[], tz_name=>'America/New_York') w;
select 'gap_start_in_gap' k, lanque_sla_minutes('2026-03-08 07:30+00', '2026-03-08 10:00+00', '02:30','06:00','00:00','00:00', makeup_days => '{2026-03-08,2026-11-01,2026-04-05,2026-10-04}'::date[], tz_name=>'America/New_York') m,
  lanque_sla_add_minutes('2026-03-08 05:00+00', 30, '02:30','06:00','00:00','00:00', makeup_days => '{2026-03-08,2026-11-01,2026-04-05,2026-10-04}'::date[], tz_name=>'America/New_York') a,
  lanque_sla_add_minutes('2026-03-08 05:00+00', 150, '02:30','06:00','00:00','00:00', makeup_days => '{2026-03-08,2026-11-01,2026-04-05,2026-10-04}'::date[], tz_name=>'America/New_York') a2;
-- ambiguous fall back: 01:30 occurs at 05:30 UTC (EDT) and 06:30 UTC (EST)
select 'amb_night' k, lanque_sla_minutes('2026-11-01 00:00 America/New_York', '2026-11-01 06:00 America/New_York', '00:00','06:00','00:00','00:00', makeup_days => '{2026-03-08,2026-11-01,2026-04-05,2026-10-04}'::date[], tz_name=>'America/New_York') m,
  lanque_sla_add_minutes('2026-11-01 00:00 America/New_York', 200, '00:00','06:00','00:00','00:00', makeup_days => '{2026-03-08,2026-11-01,2026-04-05,2026-10-04}'::date[], tz_name=>'America/New_York') a,
  lanque_is_working_time('2026-11-01 06:30+00', '01:15','01:45','00:00','00:00', makeup_days => '{2026-03-08,2026-11-01,2026-04-05,2026-10-04}'::date[], tz_name=>'America/New_York') w_second,
  lanque_is_working_time('2026-11-01 05:30+00', '01:15','01:45','00:00','00:00', makeup_days => '{2026-03-08,2026-11-01,2026-04-05,2026-10-04}'::date[], tz_name=>'America/New_York') w_first;
select 'amb_seg' k, lanque_sla_minutes('2026-11-01 04:00+00', '2026-11-01 08:00+00', '01:15','01:45','00:00','00:00', makeup_days => '{2026-03-08,2026-11-01,2026-04-05,2026-10-04}'::date[], tz_name=>'America/New_York') m;
select 'lord_howe' k, lanque_sla_minutes('2026-04-05 00:00 Australia/Lord_Howe', '2026-04-05 06:00 Australia/Lord_Howe', '00:00','06:00','00:00','00:00', makeup_days => '{2026-03-08,2026-11-01,2026-04-05,2026-10-04}'::date[], tz_name=>'Australia/Lord_Howe') m,
  lanque_sla_minutes('2026-10-04 00:00 Australia/Lord_Howe', '2026-10-04 06:00 Australia/Lord_Howe', '00:00','06:00','00:00','00:00', makeup_days => '{2026-03-08,2026-11-01,2026-04-05,2026-10-04}'::date[], tz_name=>'Australia/Lord_Howe') m2;
select '2026-03-08 02:30'::timestamp AT TIME ZONE 'America/New_York' gap_pg, '2026-11-01 01:30'::timestamp AT TIME ZONE 'America/New_York' amb_pg;
select n, lanque_sla_minutes('2026-03-06 20:00+00', '2026-03-09 20:00+00', tz_name => n) from unnest(ARRAY['US/Eastern','America/Argentina/Buenos_Aires','utc','GMT0','Etc/GMT+5','Asia/Calcutta','Factory','localtime','PST8PDT','Japan']) n;
