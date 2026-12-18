-- lanque_portable 0.1.1 -> 0.1.2
-- NULL arguments that are not allowed now raise SQLSTATE 22004 (null_value_not_allowed) with the message
--   <function_name>: argument "<param>" must not be NULL
-- (previously P0001 "argument N must not be null"). The NULL checks now run before the +/-infinity checks,
-- as in Rust lanque. The internal helper lanque_portable_null_arg(int) is replaced by
-- lanque_portable_null_arg(text, text). No public function signature changes.

DROP FUNCTION @extschema@.lanque_portable_null_arg(int);

-- 0.1.2: NULL arguments that are not allowed raise SQLSTATE 22004 (null_value_not_allowed)
-- with the message `<function_name>: argument "<param>" must not be NULL` (same as Rust lanque 0.1.2).
CREATE FUNCTION @extschema@.lanque_portable_null_arg(fn_name text, arg_name text) RETURNS void LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
BEGIN
  RAISE EXCEPTION '%: argument "%" must not be NULL', fn_name, arg_name
    USING ERRCODE = '22004';
END $f$;

CREATE OR REPLACE FUNCTION @extschema@.lanque_portable_sla_minutes_core(
    start_ts timestamptz, end_ts timestamptz, work_start time, work_end time, lunch_start time, lunch_end time,
    holidays date[], makeup_days date[], tz_name text) RETURNS float8 LANGUAGE plpgsql STABLE PARALLEL SAFE AS $f$
DECLARE
  s_us bigint; e_us bigint; ws bigint; we bigint; ls bigint; le bigint;
  h int[]; m int[]; z record; segs bigint[]; nseg int; full_day bigint := 0;
  total numeric := 0; k int; a bigint; b bigint; lo bigint; hi bigint;
  s_loc bigint; e_loc bigint; s_day bigint; e_day bigint; tod bigint;
  l_start timestamp; l_end timestamp; d date; dlast date; di int; w1 bigint; w2 bigint; base bigint;
BEGIN
  IF start_ts IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_minutes', 'start_ts'); END IF;
  IF end_ts IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_minutes', 'end_ts'); END IF;
  IF work_start IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_minutes', 'work_start'); END IF;
  IF work_end IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_minutes', 'work_end'); END IF;
  IF lunch_start IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_minutes', 'lunch_start'); END IF;
  IF lunch_end IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_minutes', 'lunch_end'); END IF;
  IF tz_name IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_minutes', 'tz_name'); END IF;
  PERFORM @extschema@.lanque_portable_reject_inf_ts(start_ts, 'lanque_sla_minutes', 'start_ts');
  PERFORM @extschema@.lanque_portable_reject_inf_ts(end_ts, 'lanque_sla_minutes', 'end_ts');
  PERFORM @extschema@.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_sla_minutes');
  s_us := @extschema@.lanque_portable_ts_us(start_ts); e_us := @extschema@.lanque_portable_ts_us(end_ts);
  ws := @extschema@.lanque_portable_t_us(work_start); we := @extschema@.lanque_portable_t_us(work_end);
  ls := @extschema@.lanque_portable_t_us(lunch_start); le := @extschema@.lanque_portable_t_us(lunch_end);
  IF e_us <= s_us OR ws >= we THEN RETURN 0.0; END IF;
  h := @extschema@.lanque_portable_darr(holidays); m := @extschema@.lanque_portable_darr(makeup_days);
  SELECT * INTO z FROM @extschema@.lanque_portable_tz(tz_name);
  segs := @extschema@.lanque_portable_segments(ws, we, ls, le);
  nseg := coalesce(array_length(segs, 1), 0) / 2;
  FOR k IN 0..nseg - 1 LOOP full_day := full_day + segs[2*k + 2] - segs[2*k + 1]; END LOOP;

  IF z.fixed_off_us IS NOT NULL THEN
    s_loc := s_us + z.fixed_off_us; e_loc := e_us + z.fixed_off_us;
    s_day := @extschema@.lanque_portable_day_floor(s_loc); e_day := @extschema@.lanque_portable_day_floor(e_loc);
    IF s_day = e_day THEN
      IF @extschema@.lanque_portable_is_bd(s_day::int, h, m) THEN
        tod := s_loc - s_day * 86400000000;
        hi := e_loc - e_day * 86400000000;
        FOR k IN 0..nseg - 1 LOOP
          a := segs[2*k + 1]; b := segs[2*k + 2];
          IF b < hi THEN hi := b; END IF;
          lo := CASE WHEN a > tod THEN a ELSE tod END;
          IF hi > lo THEN total := total + (hi - lo); END IF;
          hi := e_loc - e_day * 86400000000;
        END LOOP;
      END IF;
      RETURN total::float8 / 60000000::float8;
    END IF;
    IF @extschema@.lanque_portable_is_bd(s_day::int, h, m) THEN
      tod := s_loc - s_day * 86400000000;
      FOR k IN 0..nseg - 1 LOOP
        a := segs[2*k + 1]; b := segs[2*k + 2];
        lo := CASE WHEN a > tod THEN a ELSE tod END;
        IF b > lo THEN total := total + (b - lo); END IF;
      END LOOP;
    END IF;
    IF e_day > s_day + 1 THEN
      total := total + @extschema@.lanque_portable_bd_between((s_day + 1)::int, (e_day - 1)::int, h, m)::numeric * full_day;
    END IF;
    IF @extschema@.lanque_portable_is_bd(e_day::int, h, m) THEN
      tod := e_loc - e_day * 86400000000;
      FOR k IN 0..nseg - 1 LOOP
        a := segs[2*k + 1]; b := segs[2*k + 2];
        hi := CASE WHEN b < tod THEN b ELSE tod END;
        IF hi > a THEN total := total + (hi - a); END IF;
      END LOOP;
    END IF;
    RETURN total::float8 / 60000000::float8;
  END IF;

  -- DST-aware path: iterate local dates
  l_start := start_ts AT TIME ZONE z.pg_name;
  l_end := end_ts AT TIME ZONE z.pg_name;
  d := l_start::date; dlast := l_end::date;
  WHILE d <= dlast LOOP
    di := @extschema@.lanque_portable_d2i(d);
    IF @extschema@.lanque_portable_is_bd(di, h, m) THEN
      base := di::bigint * 86400000000;
      FOR k IN 0..nseg - 1 LOOP
        w1 := @extschema@.lanque_portable_local_us(TIMESTAMP '2000-01-01' + (base + segs[2*k + 1]) * INTERVAL '1 microsecond', z.pg_name);
        w2 := @extschema@.lanque_portable_local_us(TIMESTAMP '2000-01-01' + (base + segs[2*k + 2]) * INTERVAL '1 microsecond', z.pg_name);
        lo := CASE WHEN w1 > s_us THEN w1 ELSE s_us END;
        hi := CASE WHEN w2 < e_us THEN w2 ELSE e_us END;
        IF hi > lo THEN total := total + (hi - lo); END IF;
      END LOOP;
    END IF;
    d := d + 1;
  END LOOP;
  RETURN total::float8 / 60000000::float8;
END $f$;

CREATE OR REPLACE FUNCTION @extschema@.lanque_portable_sla_add_core(
    start_ts timestamptz, add_minutes float8, work_start time, work_end time, lunch_start time, lunch_end time,
    holidays date[], makeup_days date[], tz_name text) RETURNS timestamptz LANGUAGE plpgsql STABLE PARALLEL SAFE AS $f$
DECLARE
  s_us bigint; ws bigint; we bigint; ls bigint; le bigint;
  h int[]; m int[]; z record; segs bigint[]; nseg int; k int; a bigint; b bigint;
  rem numeric; s_loc bigint; cur_day bigint; s_tod bigint; first boolean := true; eff_a bigint; avail numeric;
  d date; di int; base bigint; w1 bigint; w2 bigint; eff bigint; guard int := 0;
BEGIN
  IF start_ts IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_add_minutes', 'start_ts'); END IF;
  IF add_minutes IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_add_minutes', 'add_minutes'); END IF;
  IF work_start IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_add_minutes', 'work_start'); END IF;
  IF work_end IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_add_minutes', 'work_end'); END IF;
  IF lunch_start IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_add_minutes', 'lunch_start'); END IF;
  IF lunch_end IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_add_minutes', 'lunch_end'); END IF;
  IF tz_name IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_add_minutes', 'tz_name'); END IF;
  PERFORM @extschema@.lanque_portable_reject_inf_ts(start_ts, 'lanque_sla_add_minutes', 'start_ts');
  PERFORM @extschema@.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_sla_add_minutes');
  IF add_minutes = 'NaN'::float8 OR add_minutes = 'Infinity'::float8 OR add_minutes = '-Infinity'::float8 OR add_minutes < 0.0 THEN
    RAISE EXCEPTION 'lanque: add_minutes must be finite and >= 0';
  END IF;
  ws := @extschema@.lanque_portable_t_us(work_start); we := @extschema@.lanque_portable_t_us(work_end);
  ls := @extschema@.lanque_portable_t_us(lunch_start); le := @extschema@.lanque_portable_t_us(lunch_end);
  IF ws >= we THEN RAISE EXCEPTION 'lanque: work_start must be before work_end'; END IF;
  rem := round(add_minutes::numeric * 60000000);
  s_us := @extschema@.lanque_portable_ts_us(start_ts);
  IF rem = 0 THEN RETURN start_ts; END IF;
  h := @extschema@.lanque_portable_darr(holidays); m := @extschema@.lanque_portable_darr(makeup_days);
  SELECT * INTO z FROM @extschema@.lanque_portable_tz(tz_name);
  segs := @extschema@.lanque_portable_segments(ws, we, ls, le);
  nseg := coalesce(array_length(segs, 1), 0) / 2;

  IF z.fixed_off_us IS NOT NULL THEN
    s_loc := s_us + z.fixed_off_us;
    cur_day := @extschema@.lanque_portable_day_floor(s_loc);
    s_tod := s_loc - cur_day * 86400000000;
    LOOP
      IF @extschema@.lanque_portable_is_bd(cur_day::int, h, m) THEN
        FOR k IN 0..nseg - 1 LOOP
          a := segs[2*k + 1]; b := segs[2*k + 2];
          eff_a := CASE WHEN first THEN CASE WHEN a > s_tod THEN a ELSE s_tod END ELSE a END;
          IF b > eff_a THEN
            avail := b - eff_a;
            IF rem <= avail THEN
              RETURN @extschema@.lanque_portable_us_ts(cur_day * 86400000000 + eff_a + rem::bigint - z.fixed_off_us);
            END IF;
            rem := rem - avail;
          END IF;
        END LOOP;
      END IF;
      first := false;
      cur_day := cur_day + 1;
    END LOOP;
  END IF;

  d := (start_ts AT TIME ZONE z.pg_name)::date;
  LOOP
    di := @extschema@.lanque_portable_d2i(d);
    IF @extschema@.lanque_portable_is_bd(di, h, m) THEN
      base := di::bigint * 86400000000;
      FOR k IN 0..nseg - 1 LOOP
        w1 := @extschema@.lanque_portable_local_us(TIMESTAMP '2000-01-01' + (base + segs[2*k + 1]) * INTERVAL '1 microsecond', z.pg_name);
        w2 := @extschema@.lanque_portable_local_us(TIMESTAMP '2000-01-01' + (base + segs[2*k + 2]) * INTERVAL '1 microsecond', z.pg_name);
        eff := CASE WHEN w1 > s_us THEN w1 ELSE s_us END;
        IF w2 > eff THEN
          avail := w2 - eff;
          IF rem <= avail THEN
            RETURN @extschema@.lanque_portable_us_ts(eff + rem::bigint);
          END IF;
          rem := rem - avail;
        END IF;
      END LOOP;
    END IF;
    d := d + 1;
    guard := guard + 1;
    IF guard > 4000000 THEN RAISE EXCEPTION 'lanque: date overflow'; END IF;
  END LOOP;
END $f$;

CREATE OR REPLACE FUNCTION @extschema@.lanque_portable_is_working_core(
    ts timestamptz, work_start time, work_end time, lunch_start time, lunch_end time,
    holidays date[], makeup_days date[], tz_name text) RETURNS boolean LANGUAGE plpgsql STABLE PARALLEL SAFE AS $f$
DECLARE
  p_us bigint; ws bigint; we bigint; ls bigint; le bigint;
  h int[]; m int[]; z record; segs bigint[]; nseg int; k int;
  loc bigint; d bigint; tod bigint; dd date; di int; base bigint; w1 bigint; w2 bigint;
BEGIN
  IF ts IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_is_working_time', 'ts'); END IF;
  IF work_start IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_is_working_time', 'work_start'); END IF;
  IF work_end IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_is_working_time', 'work_end'); END IF;
  IF lunch_start IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_is_working_time', 'lunch_start'); END IF;
  IF lunch_end IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_is_working_time', 'lunch_end'); END IF;
  IF tz_name IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_is_working_time', 'tz_name'); END IF;
  PERFORM @extschema@.lanque_portable_reject_inf_ts(ts, 'lanque_is_working_time', 'ts');
  PERFORM @extschema@.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_is_working_time');
  ws := @extschema@.lanque_portable_t_us(work_start); we := @extschema@.lanque_portable_t_us(work_end);
  ls := @extschema@.lanque_portable_t_us(lunch_start); le := @extschema@.lanque_portable_t_us(lunch_end);
  IF ws >= we THEN RETURN false; END IF;
  segs := @extschema@.lanque_portable_segments(ws, we, ls, le);
  nseg := coalesce(array_length(segs, 1), 0) / 2;
  h := @extschema@.lanque_portable_darr(holidays); m := @extschema@.lanque_portable_darr(makeup_days);
  SELECT * INTO z FROM @extschema@.lanque_portable_tz(tz_name);
  p_us := @extschema@.lanque_portable_ts_us(ts);
  IF z.fixed_off_us IS NOT NULL THEN
    loc := p_us + z.fixed_off_us;
    d := @extschema@.lanque_portable_day_floor(loc);
    IF NOT @extschema@.lanque_portable_is_bd(d::int, h, m) THEN RETURN false; END IF;
    tod := loc - d * 86400000000;
    FOR k IN 0..nseg - 1 LOOP
      IF tod >= segs[2*k + 1] AND tod < segs[2*k + 2] THEN RETURN true; END IF;
    END LOOP;
    RETURN false;
  END IF;
  dd := (ts AT TIME ZONE z.pg_name)::date;
  di := @extschema@.lanque_portable_d2i(dd);
  IF NOT @extschema@.lanque_portable_is_bd(di, h, m) THEN RETURN false; END IF;
  base := di::bigint * 86400000000;
  FOR k IN 0..nseg - 1 LOOP
    w1 := @extschema@.lanque_portable_local_us(TIMESTAMP '2000-01-01' + (base + segs[2*k + 1]) * INTERVAL '1 microsecond', z.pg_name);
    w2 := @extschema@.lanque_portable_local_us(TIMESTAMP '2000-01-01' + (base + segs[2*k + 2]) * INTERVAL '1 microsecond', z.pg_name);
    IF p_us >= w1 AND p_us < w2 THEN RETURN true; END IF;
  END LOOP;
  RETURN false;
END $f$;

CREATE OR REPLACE FUNCTION @extschema@.lanque_is_business_day(d date, holidays date[] DEFAULT ARRAY[]::date[], makeup_days date[] DEFAULT ARRAY[]::date[]) RETURNS boolean LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
BEGIN
  IF d IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_is_business_day', 'd'); END IF;
  PERFORM @extschema@.lanque_portable_reject_inf_date(d, 'lanque_is_business_day', 'd');
  PERFORM @extschema@.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_is_business_day');
  RETURN @extschema@.lanque_portable_is_bd(@extschema@.lanque_portable_d2i(d), @extschema@.lanque_portable_darr(holidays), @extschema@.lanque_portable_darr(makeup_days));
END $f$;

CREATE OR REPLACE FUNCTION @extschema@.lanque_add_business_days(d date, n integer, holidays date[] DEFAULT ARRAY[]::date[], makeup_days date[] DEFAULT ARRAY[]::date[]) RETURNS date LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
DECLARE h int[]; m int[]; step int; rem bigint; cur bigint; di int;
BEGIN
  IF d IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_add_business_days', 'd'); END IF;
  IF n IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_add_business_days', 'n'); END IF;
  PERFORM @extschema@.lanque_portable_reject_inf_date(d, 'lanque_add_business_days', 'd');
  PERFORM @extschema@.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_add_business_days');
  IF n = 0 OR n = (-2147483647 - 1) THEN RETURN d; END IF;  -- Rust: i32::abs(i32::MIN) wraps, loop never runs
  h := @extschema@.lanque_portable_darr(holidays); m := @extschema@.lanque_portable_darr(makeup_days);
  di := @extschema@.lanque_portable_d2i(d);
  step := CASE WHEN n > 0 THEN 1 ELSE -1 END;
  rem := abs(n::bigint);
  cur := di;
  WHILE rem > 0 LOOP
    cur := cur + step;
    IF cur > 2147483647 THEN cur := cur - 4294967296; END IF;   -- Rust i32 wrap
    IF cur < (-2147483647 - 1) THEN cur := cur + 4294967296; END IF;
    IF @extschema@.lanque_portable_is_bd(cur::int, h, m) THEN rem := rem - 1; END IF;
  END LOOP;
  RETURN @extschema@.lanque_portable_i2d(cur::int);
END $f$;

CREATE OR REPLACE FUNCTION @extschema@.lanque_business_days_between(start_d date, end_d date, holidays date[] DEFAULT ARRAY[]::date[], makeup_days date[] DEFAULT ARRAY[]::date[]) RETURNS integer LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
BEGIN
  IF start_d IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_business_days_between', 'start_d'); END IF;
  IF end_d IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_business_days_between', 'end_d'); END IF;
  PERFORM @extschema@.lanque_portable_reject_inf_date(start_d, 'lanque_business_days_between', 'start_d');
  PERFORM @extschema@.lanque_portable_reject_inf_date(end_d, 'lanque_business_days_between', 'end_d');
  PERFORM @extschema@.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_business_days_between');
  RETURN @extschema@.lanque_portable_bd_between(@extschema@.lanque_portable_d2i(start_d), @extschema@.lanque_portable_d2i(end_d), @extschema@.lanque_portable_darr(holidays), @extschema@.lanque_portable_darr(makeup_days));
END $f$;

CREATE OR REPLACE FUNCTION @extschema@.lanque_next_business_day(d date, holidays date[] DEFAULT ARRAY[]::date[], makeup_days date[] DEFAULT ARRAY[]::date[]) RETURNS date LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
DECLARE h int[]; m int[]; cur bigint;
BEGIN
  IF d IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_next_business_day', 'd'); END IF;
  PERFORM @extschema@.lanque_portable_reject_inf_date(d, 'lanque_next_business_day', 'd');
  PERFORM @extschema@.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_next_business_day');
  h := @extschema@.lanque_portable_darr(holidays); m := @extschema@.lanque_portable_darr(makeup_days);
  cur := @extschema@.lanque_portable_d2i(d);
  WHILE NOT @extschema@.lanque_portable_is_bd(cur::int, h, m) LOOP
    cur := cur + 1;
    IF cur > 2147483647 THEN cur := cur - 4294967296; END IF;
  END LOOP;
  RETURN @extschema@.lanque_portable_i2d(cur::int);
END $f$;

CREATE OR REPLACE FUNCTION @extschema@.lanque_month_end_business_day(year integer, month integer, holidays date[] DEFAULT ARRAY[]::date[], makeup_days date[] DEFAULT ARRAY[]::date[]) RETURNS date LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
DECLARE h int[]; m int[]; mu bigint; ny int; nm int; first_next date; cur bigint;
BEGIN
  IF year IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_month_end_business_day', 'year'); END IF;
  IF month IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_month_end_business_day', 'month'); END IF;
  PERFORM @extschema@.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_month_end_business_day');
  mu := CASE WHEN month < 0 THEN month::bigint + 4294967296 ELSE month::bigint END;  -- Rust: month as u32
  IF NOT (mu BETWEEN 1 AND 12) THEN RAISE EXCEPTION 'lanque: invalid month %', mu; END IF;
  IF mu = 12 THEN ny := year + 1; nm := 1; ELSE ny := year; nm := mu::int + 1; END IF;
  -- chrono NaiveDate::from_ymd_opt: astronomical year, valid for |year| <= 262143
  IF ny < -262143 OR ny > 262143 THEN RAISE EXCEPTION 'lanque: invalid year/month %/%', year, mu; END IF;
  first_next := make_date(CASE WHEN ny <= 0 THEN ny - 1 ELSE ny END, nm, 1);  -- PG has no year 0
  IF NOT isfinite(first_next) THEN RAISE EXCEPTION 'lanque: invalid year/month %/%', year, mu; END IF;
  h := @extschema@.lanque_portable_darr(holidays); m := @extschema@.lanque_portable_darr(makeup_days);
  cur := @extschema@.lanque_portable_d2i(first_next) - 1;
  WHILE NOT @extschema@.lanque_portable_is_bd(cur::int, h, m) LOOP cur := cur - 1; END LOOP;
  RETURN @extschema@.lanque_portable_i2d(cur::int);
END $f$;

CREATE OR REPLACE FUNCTION @extschema@.lanque_business_days_series(start_d date, end_d date, holidays date[] DEFAULT ARRAY[]::date[], makeup_days date[] DEFAULT ARRAY[]::date[]) RETURNS SETOF date LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
DECLARE h int[]; m int[]; s bigint; e bigint; cur bigint;
BEGIN
  IF start_d IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_business_days_series', 'start_d'); END IF;
  IF end_d IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_business_days_series', 'end_d'); END IF;
  PERFORM @extschema@.lanque_portable_reject_inf_date(start_d, 'lanque_business_days_series', 'start_d');
  PERFORM @extschema@.lanque_portable_reject_inf_date(end_d, 'lanque_business_days_series', 'end_d');
  PERFORM @extschema@.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_business_days_series');
  h := @extschema@.lanque_portable_darr(holidays); m := @extschema@.lanque_portable_darr(makeup_days);
  s := @extschema@.lanque_portable_d2i(start_d); e := @extschema@.lanque_portable_d2i(end_d);
  cur := s;
  WHILE cur <= e LOOP
    IF @extschema@.lanque_portable_is_bd(cur::int, h, m) THEN RETURN NEXT @extschema@.lanque_portable_i2d(cur::int); END IF;
    cur := cur + 1;
  END LOOP;
  RETURN;
END $f$;

CREATE OR REPLACE FUNCTION @extschema@.lanque_sla_breach_minutes(start_ts timestamp with time zone, end_ts timestamp with time zone, target_minutes double precision, work_start time without time zone DEFAULT '09:00:00'::time without time zone, work_end time without time zone DEFAULT '18:00:00'::time without time zone, lunch_start time without time zone DEFAULT '12:00:00'::time without time zone, lunch_end time without time zone DEFAULT '13:00:00'::time without time zone, holidays date[] DEFAULT ARRAY[]::date[], makeup_days date[] DEFAULT ARRAY[]::date[], tz_name text DEFAULT 'Asia/Taipei'::text) RETURNS double precision
 LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
DECLARE used float8; diff float8;
BEGIN
  IF start_ts IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_breach_minutes', 'start_ts'); END IF;
  IF end_ts IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_breach_minutes', 'end_ts'); END IF;
  IF target_minutes IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_breach_minutes', 'target_minutes'); END IF;
  IF work_start IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_breach_minutes', 'work_start'); END IF;
  IF work_end IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_breach_minutes', 'work_end'); END IF;
  IF lunch_start IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_breach_minutes', 'lunch_start'); END IF;
  IF lunch_end IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_breach_minutes', 'lunch_end'); END IF;
  IF tz_name IS NULL THEN PERFORM @extschema@.lanque_portable_null_arg('lanque_sla_breach_minutes', 'tz_name'); END IF;
  PERFORM @extschema@.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_sla_breach_minutes');
  used := @extschema@.lanque_portable_sla_minutes_core(start_ts, end_ts, work_start, work_end, lunch_start, lunch_end, holidays, makeup_days, tz_name);
  diff := used - target_minutes;
  -- Rust f64::max: NaN is ignored
  IF diff = 'NaN'::float8 THEN RETURN 0.0; END IF;
  IF diff > 0.0 THEN RETURN diff; END IF;
  RETURN 0.0;
END $f$;
