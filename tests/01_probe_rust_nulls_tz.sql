SET statement_timeout = '60s';
SET temp_file_limit = '1GB';
\set ON_ERROR_STOP off
\pset null '<NULL>'
SET TimeZone = 'Asia/Taipei';
-- NULL semantics
select 'ibd_null_d' k, lanque_is_business_day(NULL);
select 'ibd_null_h' k, lanque_is_business_day('2026-02-16', NULL, NULL);
select 'abd_null_n' k, lanque_add_business_days('2026-02-13', NULL);
select 'abd_null_d' k, lanque_add_business_days(NULL, 1);
select 'bdb_null' k, lanque_business_days_between(NULL, '2026-02-20');
select 'nbd_null' k, lanque_next_business_day(NULL);
select 'mebd_null_m' k, lanque_month_end_business_day(2026, NULL);
select 'series_null' k, array(select lanque_business_days_series(NULL, '2026-02-20'));
select 'sla_null_start' k, lanque_sla_minutes(NULL, '2026-02-20 10:00+08');
select 'sla_null_hol' k, lanque_sla_minutes('2026-02-13 10:00+08', '2026-02-17 10:00+08', holidays => NULL);
select 'sla_null_tz' k, lanque_sla_minutes('2026-02-13 10:00+08', '2026-02-17 10:00+08', tz_name => NULL);
select 'sla_null_ws' k, lanque_sla_minutes('2026-02-13 10:00+08', '2026-02-17 10:00+08', work_start => NULL);
select 'twh_null' k, lanque_tw_holidays(NULL);
select 'rm_null_elem' k, lanque_range_merge(ARRAY['[2026-01-01,2026-01-02)'::tstzrange, NULL]);
select 'rm_null' k, lanque_range_merge(NULL);
-- invalid
select 'mebd_bad_month' k, lanque_month_end_business_day(2026, 13);
select 'mebd_bad_year' k, lanque_month_end_business_day(0, 1);
select 'mebd_year_-1' k, lanque_month_end_business_day(-1, 1);
select 'mebd_year_big' k, lanque_month_end_business_day(300000, 1);
select 'add_neg' k, lanque_sla_add_minutes('2026-02-13 10:00+08', -1);
select 'add_nan' k, lanque_sla_add_minutes('2026-02-13 10:00+08', 'NaN');
select 'add_inf' k, lanque_sla_add_minutes('2026-02-13 10:00+08', 'Infinity');
select 'bad_tz' k, lanque_sla_minutes('2026-02-13 10:00+08', '2026-02-17 10:00+08', tz_name => 'Foo/Bar');
select 'bad_tz_iw' k, lanque_is_working_time('2026-02-13 10:00+08', tz_name => 'Foo/Bar');
select 'bad_tz_add' k, lanque_sla_add_minutes('2026-02-13 10:00+08', 5, tz_name => 'Foo/Bar');
-- holiday data
select y, lanque_tw_holidays(y), lanque_tw_makeup_days(y) from unnest(ARRAY[2023,2024,2025,2026,2027,2028]) y;
-- holidays array with NULL element
select 'h_null_elem' k, lanque_is_business_day('2026-02-16', ARRAY['2026-02-16'::date, NULL]);
-- session tz independence
select 'sla_taipei_sess' k, lanque_sla_minutes('2026-02-13 17:00+08', '2026-02-16 10:00+08');
set TimeZone='America/New_York';
select 'sla_ny_sess' k, lanque_sla_minutes('2026-02-13 17:00+08', '2026-02-16 10:00+08');
select 'add_ny_sess' k, lanque_sla_add_minutes('2026-02-13 17:00+08', 120);
set TimeZone='Asia/Taipei';
-- other tz names
select tz, lanque_sla_minutes('2026-03-06 20:00+00', '2026-03-09 20:00+00', tz_name => tz), lanque_sla_add_minutes('2026-03-06 20:00+00', 600, tz_name => tz) from unnest(ARRAY['Asia/Taipei','UTC','America/New_York','Europe/London','Australia/Sydney','asia/taipei','Asia/Taipei ']) tz;
-- DST transitions
select 'ny_spring_fwd' k, lanque_sla_minutes('2026-03-08 00:00 America/New_York', '2026-03-09 00:00 America/New_York', tz_name => 'America/New_York');
select 'ny_fall_back' k, lanque_sla_minutes('2026-11-01 00:00 America/New_York', '2026-11-02 00:00 America/New_York', tz_name => 'America/New_York');
