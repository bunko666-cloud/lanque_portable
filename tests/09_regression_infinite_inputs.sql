-- lanque 0.1.1 regression: +/-infinity scalar date / timestamptz inputs are rejected (SQLSTATE 22008).
-- Run with ON_ERROR_STOP off; every call below that passes infinity must raise
--   ERROR:  lanque_<fn>: infinite date|timestamp is not supported (argument "...")
SET statement_timeout = '10s';
SET temp_file_limit = '1GB';
\set VERBOSITY verbose

-- expects ERROR:  22008: lanque_is_business_day: infinite date is not supported (argument "d")
SELECT lanque_is_business_day('infinity');
-- expects ERROR:  22008: lanque_is_business_day: infinite date is not supported (argument "d")
SELECT lanque_is_business_day('-infinity');
-- expects ERROR:  22008: lanque_is_business_day: infinite date is not supported (argument "holidays")
SELECT lanque_is_business_day('2026-01-05', ARRAY['infinity']::date[]);          -- infinite holiday
-- expects ERROR:  22008: lanque_add_business_days: infinite date is not supported (argument "d")
SELECT lanque_add_business_days('infinity', 0);
-- expects ERROR:  22008: lanque_add_business_days: infinite date is not supported (argument "d")
SELECT lanque_add_business_days('infinity', -1);
-- expects ERROR:  22008: lanque_add_business_days: infinite date is not supported (argument "d")
SELECT lanque_add_business_days('-infinity', 1);
-- expects ERROR:  22008: lanque_add_business_days: infinite date is not supported (argument "d")
SELECT lanque_add_business_days('-infinity', -1);
-- expects ERROR:  22008: lanque_business_days_between: infinite date is not supported (argument "start_d")
SELECT lanque_business_days_between('-infinity', '2026-01-01');
-- expects ERROR:  22008: lanque_business_days_between: infinite date is not supported (argument "end_d")
SELECT lanque_business_days_between('2026-01-01', 'infinity');
-- expects ERROR:  22008: lanque_next_business_day: infinite date is not supported (argument "d")
SELECT lanque_next_business_day('infinity');
-- expects ERROR:  22008: lanque_next_business_day: infinite date is not supported (argument "d")
SELECT lanque_next_business_day('-infinity');
-- expects ERROR:  22008: lanque_month_end_business_day: infinite date is not supported (argument "holidays")
SELECT lanque_month_end_business_day(2026, 1, ARRAY['-infinity']::date[]);
-- expects ERROR:  22008: lanque_business_days_series: infinite date is not supported (argument "end_d")
SELECT * FROM lanque_business_days_series('2026-01-01', 'infinity');          -- 0.1.0 could exhaust memory
-- expects ERROR:  22008: lanque_business_days_series: infinite date is not supported (argument "start_d")
SELECT * FROM lanque_business_days_series('-infinity', '2026-01-05');
-- expects ERROR:  22008: lanque_sla_minutes: infinite timestamp is not supported (argument "end_ts")
SELECT lanque_sla_minutes('2026-01-05', 'infinity');
-- expects ERROR:  22008: lanque_sla_minutes: infinite timestamp is not supported (argument "start_ts")
SELECT lanque_sla_minutes('-infinity', '2026-01-05');
-- expects ERROR:  22008: lanque_sla_add_minutes: infinite timestamp is not supported (argument "start_ts")
SELECT lanque_sla_add_minutes('infinity', 60);
-- expects ERROR:  22008: lanque_sla_add_minutes: infinite timestamp is not supported (argument "start_ts")
SELECT lanque_sla_add_minutes('-infinity', 60);
-- expects ERROR:  22008: lanque_is_working_time: infinite timestamp is not supported (argument "ts")
SELECT lanque_is_working_time('infinity');
-- expects ERROR:  22008: lanque_sla_minutes: infinite timestamp is not supported (argument "end_ts")
SELECT lanque_sla_breach_minutes('2026-01-05', 'infinity', 60);

-- Unbounded tstzrange bounds are still supported ("infinite" there means "no bound"):
-- expects {"(,)"}
SELECT lanque_range_merge(ARRAY['(,2026-01-02)', '[2026-01-01,)']::tstzrange[]);   -- {"(,)"}
-- expects {"(,\"2026-01-01 00:00:00+08\")","[\"2026-01-02 00:00:00+08\",)"}
SELECT lanque_range_subtract('(,)', ARRAY['[2026-01-01,2026-01-02)']::tstzrange[]);
-- expects 86400
SELECT lanque_range_overlap_seconds(ARRAY['(,2026-01-02)']::tstzrange[], ARRAY['[2026-01-01,)']::tstzrange[]); -- 86400

-- Finite inputs are unchanged:
-- expects true | 2026-01-08
SELECT lanque_is_business_day('2026-01-05'), lanque_add_business_days('2026-01-05', 3);
