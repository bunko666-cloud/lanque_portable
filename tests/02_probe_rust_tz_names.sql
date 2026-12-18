SET statement_timeout = '60s';
SET temp_file_limit = '1GB';
\pset null '<NULL>'
select tz, lanque_sla_minutes('2026-03-06 20:00+00', '2026-03-09 20:00+00', tz_name => tz) m, lanque_sla_add_minutes('2026-03-06 20:00+00', 600, tz_name => tz) a from unnest(ARRAY['Asia/Taipei','UTC','Etc/UTC','GMT','Asia/Tokyo','Asia/Kolkata','America/New_York','Europe/London','Australia/Sydney','Asia/Taipei ']) tz;
-- DST weekday spans
select 'ny_spring_fwd' k, lanque_sla_minutes('2026-03-06 16:00 America/New_York', '2026-03-09 10:00 America/New_York', tz_name => 'America/New_York'), lanque_sla_add_minutes('2026-03-06 16:00 America/New_York', 150, tz_name => 'America/New_York');
select 'ny_fall_back' k, lanque_sla_minutes('2026-10-30 16:00 America/New_York', '2026-11-02 10:00 America/New_York', tz_name => 'America/New_York'), lanque_sla_add_minutes('2026-10-30 16:00 America/New_York', 150, tz_name => 'America/New_York');
select 'lord_howe' k, lanque_sla_minutes('2026-04-03 16:00 Australia/Lord_Howe', '2026-04-07 10:00 Australia/Lord_Howe', tz_name => 'Australia/Lord_Howe');
-- work hours edge
select 'ws>=we' k, lanque_sla_minutes('2026-02-13 10:00+08', '2026-02-13 17:00+08', '18:00', '09:00');
select 'ws>=we add' k, lanque_sla_add_minutes('2026-02-13 10:00+08', 10, '18:00', '09:00');
select 'lunch outside' k, lanque_sla_minutes('2026-02-13 08:00+08', '2026-02-13 19:00+08', '09:00', '18:00', '08:00', '10:00');
select 'no lunch' k, lanque_sla_minutes('2026-02-13 08:00+08', '2026-02-13 19:00+08', '09:00', '18:00', '13:00', '12:00');
select '24h end' k, lanque_sla_minutes('2026-02-13 08:00+08', '2026-02-14 01:00+08', '00:00', '24:00', '00:00', '00:00');
select 'close<open' k, lanque_sla_minutes('2026-02-13 17:00+08', '2026-02-13 10:00+08');
select 'same' k, lanque_sla_minutes('2026-02-13 10:00+08', '2026-02-13 10:00+08');
select 'inf ts' k, lanque_sla_minutes('-infinity', 'infinity');
select 'inf add' k, lanque_sla_add_minutes('infinity', 10);
select 'add 0 weekend' k, lanque_sla_add_minutes('2026-02-14 10:00+08', 0);
select 'iw boundary' k, lanque_is_working_time('2026-02-13 18:00+08'), lanque_is_working_time('2026-02-13 17:59:59+08'), lanque_is_working_time('2026-02-13 12:30+08'), lanque_is_working_time('2026-02-13 13:00+08');
select 'series rev' k, array(select lanque_business_days_series('2026-02-20','2026-02-13'));
select 'series inf' k, array(select lanque_business_days_series('-infinity','2026-02-13'));
select 'abd inf' k, lanque_add_business_days('infinity', 1), lanque_add_business_days('2026-02-13', 2147483647);
select 'breach' k, lanque_sla_breach_minutes('2026-02-13 10:00+08', '2026-02-13 17:00+08', 100), lanque_sla_breach_minutes('2026-02-13 10:00+08', '2026-02-13 17:00+08', 'NaN');
-- ranges
select 'rm inf' k, lanque_range_merge(ARRAY['(,2026-01-02)'::tstzrange, '[2026-01-05,)'::tstzrange]);
select 'rm empty' k, lanque_range_merge(ARRAY['empty'::tstzrange]), lanque_range_merge('{}');
select 'rm incl' k, lanque_range_merge(ARRAY['[2026-01-01,2026-01-02]'::tstzrange, '(2026-01-02,2026-01-03]'::tstzrange]);
select 'rm adj' k, lanque_range_merge(ARRAY['[2026-01-01,2026-01-02)'::tstzrange, '[2026-01-02,2026-01-03)'::tstzrange]);
select 'rs' k, lanque_range_subtract('[2026-01-01,2026-01-10)', ARRAY['[2026-01-02,2026-01-03)', '(,2026-01-01]']);
select 'rs inf' k, lanque_range_subtract('(,)', ARRAY['[2026-01-02,2026-01-03)']);
select 'tot inf' k, lanque_range_total_seconds(ARRAY['(,2026-01-02)'::tstzrange]);
select 'tot' k, lanque_range_total_seconds(ARRAY['[2026-01-01,2026-01-02)'::tstzrange, '[2026-01-01 12:00,2026-01-03)'::tstzrange]);
