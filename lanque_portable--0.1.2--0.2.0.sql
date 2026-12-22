-- lanque_portable 0.1.2 -> 0.2.0
-- Adds lanque_rrule_expand, matching Rust lanque 0.2.0.
-- Supported parts: FREQ (DAILY, WEEKLY, MONTHLY, YEARLY), INTERVAL, COUNT, UNTIL,
-- BYDAY, BYMONTHDAY, BYMONTH, WKST.

CREATE FUNCTION @extschema@.lanque_rrule_expand(
    dtstart date,
    rrule text,
    window_end date DEFAULT NULL,
    max_results integer DEFAULT 1000
) RETURNS date[]
LANGUAGE plpgsql
IMMUTABLE
PARALLEL SAFE
AS $fn$
DECLARE
    text_rule text;
    part text;
    k text;
    v text;
    item text;
    freq text;
    interval_n integer := 1;
    count_n integer;
    until_d date;
    byday_ord integer[] := ARRAY[]::integer[];
    byday_wd integer[] := ARRAY[]::integer[];
    bymonthday integer[] := ARRAY[]::integer[];
    bymonth integer[] := ARRAY[]::integer[];
    wkst integer := 0;
    seen text[] := ARRAY[]::text[];
    prefix text;
    code text;
    n integer;
    out_days date[] := ARRAY[]::date[];
    scanned integer := 0;
    limit_n integer;
    cur date;
    anchor date;
    week_i integer;
    base date;
    offset_i integer;
    d date;
    step integer;
    y integer;
    m integer;
    dim integer;
    day integer;
    months integer[];
    cands date[];
    stop boolean;
    keep boolean;
    end_bound date;
    wd integer;
    i integer;
    matched boolean;
    nth integer;
    from_end integer;
    doy integer;
    diy integer;
    first_wd integer;
    last_wd integer;
    delta integer;
    back integer;
    target integer;
    expanded_by_day boolean;
    has_ord boolean;
    all_plain boolean;
    until_txt text;
    date_part text;
BEGIN
    IF dtstart IS NULL THEN
        PERFORM @extschema@.lanque_portable_null_arg('lanque_rrule_expand', 'dtstart');
    END IF;
    IF rrule IS NULL THEN
        PERFORM @extschema@.lanque_portable_null_arg('lanque_rrule_expand', 'rrule');
    END IF;
    PERFORM @extschema@.lanque_portable_reject_inf_date(dtstart, 'lanque_rrule_expand', 'dtstart');
    PERFORM @extschema@.lanque_portable_reject_inf_date(window_end, 'lanque_rrule_expand', 'window_end');

    IF max_results IS NULL OR max_results < 1 OR max_results > 10000 THEN
        RAISE EXCEPTION 'lanque_rrule_expand: max_results must be between 1 and 10000, got %', coalesce(max_results::text, 'NULL')
            USING ERRCODE = '22023';
    END IF;

    text_rule := btrim(rrule);
    IF left(text_rule, 6) = 'RRULE:' THEN
        text_rule := btrim(substr(text_rule, 7));
    END IF;
    IF text_rule = '' THEN
        RAISE EXCEPTION 'lanque_rrule_expand: rrule must not be empty' USING ERRCODE = '22023';
    END IF;

    FOREACH part IN ARRAY string_to_array(text_rule, ';') LOOP
        part := btrim(part);
        IF part = '' THEN
            CONTINUE;
        END IF;
        IF position('=' IN part) = 0 THEN
            RAISE EXCEPTION 'lanque_rrule_expand: rule part "%" must be KEY=VALUE', part USING ERRCODE = '22023';
        END IF;
        k := upper(btrim(split_part(part, '=', 1)));
        v := btrim(substr(part, position('=' IN part) + 1));
        IF k = ANY (seen) THEN
            RAISE EXCEPTION 'lanque_rrule_expand: duplicate rule part %', k USING ERRCODE = '22023';
        END IF;
        seen := seen || k;
        IF k = 'FREQ' THEN
            freq := upper(v);
            IF freq NOT IN ('DAILY', 'WEEKLY', 'MONTHLY', 'YEARLY') THEN
                RAISE EXCEPTION 'lanque_rrule_expand: FREQ must be DAILY, WEEKLY, MONTHLY or YEARLY, got "%"', freq USING ERRCODE = '22023';
            END IF;
        ELSIF k = 'INTERVAL' THEN
            IF v !~ '^[+-]?[0-9]+$' THEN
                RAISE EXCEPTION 'lanque_rrule_expand: INTERVAL must be an integer, got "%"', v USING ERRCODE = '22023';
            END IF;
            interval_n := v::integer;
            IF interval_n < 1 OR interval_n > 1000 THEN
                RAISE EXCEPTION 'lanque_rrule_expand: INTERVAL must be between 1 and 1000, got %', interval_n USING ERRCODE = '22023';
            END IF;
        ELSIF k = 'COUNT' THEN
            IF v !~ '^[+-]?[0-9]+$' THEN
                RAISE EXCEPTION 'lanque_rrule_expand: COUNT must be an integer, got "%"', v USING ERRCODE = '22023';
            END IF;
            count_n := v::integer;
            IF count_n < 1 OR count_n > 10000 THEN
                RAISE EXCEPTION 'lanque_rrule_expand: COUNT must be between 1 and 10000, got %', count_n USING ERRCODE = '22023';
            END IF;
        ELSIF k = 'UNTIL' THEN
            until_txt := regexp_replace(btrim(v), 'Z$', '');
            date_part := split_part(until_txt, 'T', 1);
            IF date_part !~ '^[0-9]{8}$' THEN
                RAISE EXCEPTION 'lanque_rrule_expand: UNTIL must be YYYYMMDD or YYYYMMDDTHHMMSSZ, got "%"', until_txt USING ERRCODE = '22023';
            END IF;
            BEGIN
                until_d := to_date(date_part, 'YYYYMMDD');
            EXCEPTION WHEN others THEN
                RAISE EXCEPTION 'lanque_rrule_expand: UNTIL is not a valid date: "%"', date_part USING ERRCODE = '22023';
            END;
            IF to_char(until_d, 'YYYYMMDD') <> date_part THEN
                RAISE EXCEPTION 'lanque_rrule_expand: UNTIL is not a valid date: "%"', date_part USING ERRCODE = '22023';
            END IF;
        ELSIF k = 'BYDAY' THEN
            FOREACH item IN ARRAY string_to_array(v, ',') LOOP
                item := btrim(item);
                IF length(item) < 2 THEN
                    RAISE EXCEPTION 'lanque_rrule_expand: invalid BYDAY value "%"', item USING ERRCODE = '22023';
                END IF;
                code := upper(right(item, 2));
                wd := CASE code
                    WHEN 'MO' THEN 0 WHEN 'TU' THEN 1 WHEN 'WE' THEN 2 WHEN 'TH' THEN 3
                    WHEN 'FR' THEN 4 WHEN 'SA' THEN 5 WHEN 'SU' THEN 6 ELSE NULL END;
                IF wd IS NULL THEN
                    RAISE EXCEPTION 'lanque_rrule_expand: invalid BYDAY value "%"', item USING ERRCODE = '22023';
                END IF;
                prefix := left(item, length(item) - 2);
                IF prefix = '' THEN
                    byday_ord := byday_ord || NULL::integer;
                    byday_wd := byday_wd || wd;
                ELSE
                    IF prefix !~ '^[+-]?[0-9]+$' THEN
                        RAISE EXCEPTION 'lanque_rrule_expand: invalid BYDAY ordinal in "%"', item USING ERRCODE = '22023';
                    END IF;
                    n := prefix::integer;
                    IF n = 0 OR n < -53 OR n > 53 THEN
                        RAISE EXCEPTION 'lanque_rrule_expand: BYDAY ordinal must be between -53 and 53 and not 0, got "%"', item USING ERRCODE = '22023';
                    END IF;
                    byday_ord := byday_ord || n;
                    byday_wd := byday_wd || wd;
                END IF;
            END LOOP;
            IF coalesce(array_length(byday_wd, 1), 0) = 0 THEN
                RAISE EXCEPTION 'lanque_rrule_expand: BYDAY must not be empty' USING ERRCODE = '22023';
            END IF;
        ELSIF k = 'BYMONTHDAY' THEN
            FOREACH item IN ARRAY string_to_array(v, ',') LOOP
                item := btrim(item);
                IF item !~ '^[+-]?[0-9]+$' THEN
                    RAISE EXCEPTION 'lanque_rrule_expand: BYMONTHDAY must be an integer, got "%"', item USING ERRCODE = '22023';
                END IF;
                n := item::integer;
                IF n = 0 OR n < -31 OR n > 31 THEN
                    RAISE EXCEPTION 'lanque_rrule_expand: BYMONTHDAY must be between -31 and 31 and not 0, got %', n USING ERRCODE = '22023';
                END IF;
                bymonthday := bymonthday || n;
            END LOOP;
        ELSIF k = 'BYMONTH' THEN
            FOREACH item IN ARRAY string_to_array(v, ',') LOOP
                item := btrim(item);
                IF item !~ '^[+-]?[0-9]+$' THEN
                    RAISE EXCEPTION 'lanque_rrule_expand: BYMONTH must be an integer, got "%"', item USING ERRCODE = '22023';
                END IF;
                n := item::integer;
                IF n < 1 OR n > 12 THEN
                    RAISE EXCEPTION 'lanque_rrule_expand: BYMONTH must be between 1 and 12, got %', n USING ERRCODE = '22023';
                END IF;
                bymonth := bymonth || n;
            END LOOP;
        ELSIF k = 'WKST' THEN
            wkst := CASE upper(v)
                WHEN 'MO' THEN 0 WHEN 'TU' THEN 1 WHEN 'WE' THEN 2 WHEN 'TH' THEN 3
                WHEN 'FR' THEN 4 WHEN 'SA' THEN 5 WHEN 'SU' THEN 6 ELSE NULL END;
            IF wkst IS NULL THEN
                RAISE EXCEPTION 'lanque_rrule_expand: WKST must be MO..SU, got "%"', v USING ERRCODE = '22023';
            END IF;
        ELSE
            RAISE EXCEPTION 'lanque_rrule_expand: unsupported rule part %; supported parts are FREQ, INTERVAL, COUNT, UNTIL, BYDAY, BYMONTHDAY, BYMONTH, WKST', k
                USING ERRCODE = '22023';
        END IF;
    END LOOP;

    IF freq IS NULL THEN
        RAISE EXCEPTION 'lanque_rrule_expand: FREQ is required' USING ERRCODE = '22023';
    END IF;
    IF count_n IS NOT NULL AND until_d IS NOT NULL THEN
        RAISE EXCEPTION 'lanque_rrule_expand: COUNT and UNTIL must not both be present' USING ERRCODE = '22023';
    END IF;
    IF freq IN ('DAILY', 'WEEKLY') THEN
        FOR i IN 1..coalesce(array_length(byday_ord, 1), 0) LOOP
            IF byday_ord[i] IS NOT NULL THEN
                RAISE EXCEPTION 'lanque_rrule_expand: BYDAY ordinals are not allowed with FREQ=%', freq USING ERRCODE = '22023';
            END IF;
        END LOOP;
    END IF;
    IF coalesce(array_length(bymonthday, 1), 0) > 0 AND freq IN ('DAILY', 'WEEKLY') THEN
        RAISE EXCEPTION 'lanque_rrule_expand: BYMONTHDAY is only supported with FREQ=MONTHLY or FREQ=YEARLY' USING ERRCODE = '22023';
    END IF;
    IF count_n IS NULL AND until_d IS NULL AND window_end IS NULL THEN
        RAISE EXCEPTION 'lanque_rrule_expand: rule has neither COUNT nor UNTIL; pass window_end to bound the expansion' USING ERRCODE = '22023';
    END IF;
    IF window_end IS NOT NULL AND window_end < dtstart THEN
        RAISE EXCEPTION 'lanque_rrule_expand: window_end must not be earlier than dtstart' USING ERRCODE = '22023';
    END IF;

    limit_n := least(coalesce(count_n, max_results), max_results);

    IF freq = 'DAILY' THEN
        cur := dtstart;
        LOOP
            scanned := scanned + 1;
            IF scanned > 200000 THEN
                RAISE EXCEPTION 'lanque_rrule_expand: expansion scanned too many days' USING ERRCODE = '22023';
            END IF;
            wd := extract(isodow FROM cur)::integer - 1;
            matched := coalesce(array_length(bymonth, 1), 0) = 0 OR extract(month FROM cur)::integer = ANY (bymonth);
            IF matched AND coalesce(array_length(byday_wd, 1), 0) > 0 THEN
                matched := wd = ANY (byday_wd);
            END IF;
            IF matched THEN
                IF cur >= dtstart
                   AND (until_d IS NULL OR cur <= until_d)
                   AND (window_end IS NULL OR cur <= window_end) THEN
                    IF coalesce(array_length(out_days, 1), 0) = 0 OR out_days[array_length(out_days, 1)] <> cur THEN
                        out_days := out_days || cur;
                    END IF;
                    IF coalesce(array_length(out_days, 1), 0) >= limit_n THEN
                        EXIT;
                    END IF;
                ELSIF (until_d IS NOT NULL AND cur > until_d) OR (window_end IS NOT NULL AND cur > window_end) THEN
                    EXIT;
                END IF;
            ELSE
                end_bound := coalesce(until_d, window_end);
                IF window_end IS NOT NULL AND until_d IS NOT NULL THEN
                    end_bound := least(window_end, until_d);
                END IF;
                IF end_bound IS NOT NULL AND cur > end_bound THEN
                    EXIT;
                END IF;
            END IF;
            cur := cur + interval_n;
            end_bound := coalesce(window_end, until_d);
            IF end_bound IS NOT NULL AND count_n IS NULL AND cur > end_bound THEN
                EXIT;
            END IF;
        END LOOP;
    ELSIF freq = 'WEEKLY' THEN
        wd := extract(isodow FROM dtstart)::integer - 1;
        back := (wd + 7 - wkst) % 7;
        anchor := dtstart - back;
        week_i := 0;
        LOOP
            scanned := scanned + 1;
            IF scanned > 200000 THEN
                RAISE EXCEPTION 'lanque_rrule_expand: expansion scanned too many weeks' USING ERRCODE = '22023';
            END IF;
            base := anchor + (week_i * interval_n * 7);
            cands := ARRAY[]::date[];
            IF coalesce(array_length(byday_wd, 1), 0) = 0 THEN
                cands := ARRAY[dtstart + (week_i * interval_n * 7)];
            ELSE
                FOR offset_i IN 0..6 LOOP
                    d := base + offset_i;
                    wd := extract(isodow FROM d)::integer - 1;
                    IF wd = ANY (byday_wd)
                       AND (coalesce(array_length(bymonth, 1), 0) = 0 OR extract(month FROM d)::integer = ANY (bymonth)) THEN
                        cands := cands || d;
                    END IF;
                END LOOP;
            END IF;
            SELECT coalesce(array_agg(x ORDER BY x), ARRAY[]::date[]) INTO cands FROM unnest(cands) AS x;
            stop := false;
            FOREACH d IN ARRAY cands LOOP
                IF coalesce(array_length(bymonth, 1), 0) > 0 AND NOT (extract(month FROM d)::integer = ANY (bymonth)) THEN
                    CONTINUE;
                END IF;
                IF d < dtstart THEN
                    CONTINUE;
                END IF;
                IF until_d IS NOT NULL AND d > until_d THEN
                    stop := true;
                    EXIT;
                END IF;
                IF window_end IS NOT NULL AND d > window_end THEN
                    stop := true;
                    EXIT;
                END IF;
                IF coalesce(array_length(out_days, 1), 0) = 0 OR out_days[array_length(out_days, 1)] <> d THEN
                    out_days := out_days || d;
                END IF;
                IF coalesce(array_length(out_days, 1), 0) >= limit_n THEN
                    stop := true;
                    EXIT;
                END IF;
            END LOOP;
            EXIT WHEN stop;
            end_bound := NULL;
            IF window_end IS NOT NULL AND until_d IS NOT NULL THEN
                end_bound := least(window_end, until_d);
            ELSE
                end_bound := coalesce(window_end, until_d);
            END IF;
            IF end_bound IS NOT NULL AND base > end_bound AND (base + 6) > end_bound THEN
                EXIT;
            END IF;
            week_i := week_i + 1;
        END LOOP;
    ELSIF freq = 'MONTHLY' THEN
        step := 0;
        LOOP
            scanned := scanned + 1;
            IF scanned > 200000 THEN
                RAISE EXCEPTION 'lanque_rrule_expand: expansion scanned too many months' USING ERRCODE = '22023';
            END IF;
            y := extract(year FROM dtstart)::integer;
            m := extract(month FROM dtstart)::integer;
            n := y * 12 + (m - 1) + step * interval_n;
            y := n / 12;
            m := (n % 12) + 1;
            BEGIN
                base := make_date(y, m, 1);
            EXCEPTION WHEN others THEN
                EXIT;
            END;
            end_bound := NULL;
            IF window_end IS NOT NULL AND until_d IS NOT NULL THEN
                end_bound := least(window_end, until_d);
            ELSE
                end_bound := coalesce(window_end, until_d);
            END IF;
            IF end_bound IS NOT NULL AND base > end_bound THEN
                EXIT;
            END IF;
            IF coalesce(array_length(bymonth, 1), 0) = 0 OR m = ANY (bymonth) THEN
                dim := extract(day FROM (base + interval '1 month' - interval '1 day'))::integer;
                cands := ARRAY[]::date[];
                IF coalesce(array_length(bymonthday, 1), 0) > 0 OR coalesce(array_length(byday_wd, 1), 0) > 0 THEN
                    FOR day IN 1..dim LOOP
                        d := make_date(y, m, day);
                        matched := true;
                        IF coalesce(array_length(bymonthday, 1), 0) > 0 THEN
                            matched := false;
                            FOREACH n IN ARRAY bymonthday LOOP
                                IF n > 0 AND n = day THEN
                                    matched := true;
                                ELSIF n < 0 AND (dim + n + 1) = day THEN
                                    matched := true;
                                END IF;
                            END LOOP;
                        END IF;
                        IF matched AND coalesce(array_length(byday_wd, 1), 0) > 0 THEN
                            matched := false;
                            wd := extract(isodow FROM d)::integer - 1;
                            FOR i IN 1..array_length(byday_wd, 1) LOOP
                                IF wd = byday_wd[i] THEN
                                    IF byday_ord[i] IS NULL THEN
                                        matched := true;
                                    ELSIF byday_ord[i] > 0 THEN
                                        nth := (day - 1) / 7 + 1;
                                        IF nth = byday_ord[i] THEN
                                            matched := true;
                                        END IF;
                                    ELSE
                                        from_end := (dim - day) / 7 + 1;
                                        IF -from_end = byday_ord[i] THEN
                                            matched := true;
                                        END IF;
                                    END IF;
                                END IF;
                            END LOOP;
                        END IF;
                        IF matched THEN
                            cands := cands || d;
                        END IF;
                    END LOOP;
                ELSIF extract(day FROM dtstart)::integer <= dim THEN
                    cands := ARRAY[make_date(y, m, extract(day FROM dtstart)::integer)];
                END IF;
                SELECT coalesce(array_agg(x ORDER BY x), ARRAY[]::date[]) INTO cands FROM unnest(cands) AS x;
                stop := false;
                FOREACH d IN ARRAY cands LOOP
                    IF d < dtstart THEN
                        CONTINUE;
                    END IF;
                    IF until_d IS NOT NULL AND d > until_d THEN
                        stop := true;
                        EXIT;
                    END IF;
                    IF window_end IS NOT NULL AND d > window_end THEN
                        stop := true;
                        EXIT;
                    END IF;
                    IF coalesce(array_length(out_days, 1), 0) = 0 OR out_days[array_length(out_days, 1)] <> d THEN
                        out_days := out_days || d;
                    END IF;
                    IF coalesce(array_length(out_days, 1), 0) >= limit_n THEN
                        stop := true;
                        EXIT;
                    END IF;
                END LOOP;
                EXIT WHEN stop;
            END IF;
            step := step + 1;
        END LOOP;
    ELSE
        step := 0;
        LOOP
            scanned := scanned + 1;
            IF scanned > 200000 THEN
                RAISE EXCEPTION 'lanque_rrule_expand: expansion scanned too many years' USING ERRCODE = '22023';
            END IF;
            y := extract(year FROM dtstart)::integer + step * interval_n;
            BEGIN
                base := make_date(y, 1, 1);
            EXCEPTION WHEN others THEN
                EXIT;
            END;
            end_bound := NULL;
            IF window_end IS NOT NULL AND until_d IS NOT NULL THEN
                end_bound := least(window_end, until_d);
            ELSE
                end_bound := coalesce(window_end, until_d);
            END IF;
            IF end_bound IS NOT NULL AND base > end_bound THEN
                EXIT;
            END IF;
            IF coalesce(array_length(bymonth, 1), 0) = 0 THEN
                months := ARRAY[extract(month FROM dtstart)::integer];
            ELSE
                SELECT array_agg(DISTINCT x ORDER BY x) INTO months FROM unnest(bymonth) AS x;
            END IF;
            expanded_by_day := coalesce(array_length(byday_wd, 1), 0) > 0 OR coalesce(array_length(bymonthday, 1), 0) > 0;
            has_ord := false;
            all_plain := true;
            FOR i IN 1..coalesce(array_length(byday_ord, 1), 0) LOOP
                IF byday_ord[i] IS NOT NULL THEN
                    has_ord := true;
                    all_plain := false;
                END IF;
            END LOOP;
            cands := ARRAY[]::date[];
            IF NOT expanded_by_day THEN
                FOREACH m IN ARRAY months LOOP
                    dim := extract(day FROM (make_date(y, m, 1) + interval '1 month' - interval '1 day'))::integer;
                    IF extract(day FROM dtstart)::integer <= dim THEN
                        cands := cands || make_date(y, m, extract(day FROM dtstart)::integer);
                    END IF;
                END LOOP;
            ELSIF coalesce(array_length(bymonth, 1), 0) = 0 AND coalesce(array_length(bymonthday, 1), 0) = 0 AND has_ord THEN
                diy := extract(doy FROM make_date(y, 12, 31))::integer;
                FOR doy IN 1..diy LOOP
                    d := make_date(y, 1, 1) + (doy - 1);
                    wd := extract(isodow FROM d)::integer - 1;
                    matched := false;
                    FOR i IN 1..array_length(byday_wd, 1) LOOP
                        IF wd = byday_wd[i] THEN
                            IF byday_ord[i] IS NULL THEN
                                matched := true;
                            ELSIF byday_ord[i] > 0 THEN
                                first_wd := extract(isodow FROM make_date(y, 1, 1))::integer - 1;
                                delta := (byday_wd[i] + 7 - first_wd) % 7;
                                target := 1 + delta + (byday_ord[i] - 1) * 7;
                                IF doy = target THEN
                                    matched := true;
                                END IF;
                            ELSE
                                last_wd := extract(isodow FROM make_date(y, 12, 31))::integer - 1;
                                back := (last_wd + 7 - byday_wd[i]) % 7;
                                target := diy - back - ((-byday_ord[i]) - 1) * 7;
                                IF doy = target THEN
                                    matched := true;
                                END IF;
                            END IF;
                        END IF;
                    END LOOP;
                    IF matched THEN
                        cands := cands || d;
                    END IF;
                END LOOP;
            ELSIF coalesce(array_length(bymonth, 1), 0) = 0
                  AND coalesce(array_length(byday_wd, 1), 0) > 0
                  AND all_plain
                  AND coalesce(array_length(bymonthday, 1), 0) = 0 THEN
                diy := extract(doy FROM make_date(y, 12, 31))::integer;
                FOR doy IN 1..diy LOOP
                    d := make_date(y, 1, 1) + (doy - 1);
                    wd := extract(isodow FROM d)::integer - 1;
                    IF wd = ANY (byday_wd) THEN
                        cands := cands || d;
                    END IF;
                END LOOP;
            ELSE
                FOREACH m IN ARRAY months LOOP
                    dim := extract(day FROM (make_date(y, m, 1) + interval '1 month' - interval '1 day'))::integer;
                    FOR day IN 1..dim LOOP
                        d := make_date(y, m, day);
                        matched := true;
                        IF coalesce(array_length(bymonthday, 1), 0) > 0 THEN
                            matched := false;
                            FOREACH n IN ARRAY bymonthday LOOP
                                IF n > 0 AND n = day THEN
                                    matched := true;
                                ELSIF n < 0 AND (dim + n + 1) = day THEN
                                    matched := true;
                                END IF;
                            END LOOP;
                        END IF;
                        IF matched AND coalesce(array_length(byday_wd, 1), 0) > 0 THEN
                            matched := false;
                            wd := extract(isodow FROM d)::integer - 1;
                            FOR i IN 1..array_length(byday_wd, 1) LOOP
                                IF wd = byday_wd[i] THEN
                                    IF byday_ord[i] IS NULL THEN
                                        matched := true;
                                    ELSIF byday_ord[i] > 0 THEN
                                        nth := (day - 1) / 7 + 1;
                                        IF nth = byday_ord[i] THEN
                                            matched := true;
                                        END IF;
                                    ELSE
                                        from_end := (dim - day) / 7 + 1;
                                        IF -from_end = byday_ord[i] THEN
                                            matched := true;
                                        END IF;
                                    END IF;
                                END IF;
                            END LOOP;
                        END IF;
                        IF matched THEN
                            cands := cands || d;
                        END IF;
                    END LOOP;
                END LOOP;
            END IF;
            SELECT coalesce(array_agg(DISTINCT x ORDER BY x), ARRAY[]::date[]) INTO cands FROM unnest(cands) AS x;
            stop := false;
            FOREACH d IN ARRAY cands LOOP
                IF d < dtstart THEN
                    CONTINUE;
                END IF;
                IF until_d IS NOT NULL AND d > until_d THEN
                    stop := true;
                    EXIT;
                END IF;
                IF window_end IS NOT NULL AND d > window_end THEN
                    stop := true;
                    EXIT;
                END IF;
                IF coalesce(array_length(out_days, 1), 0) = 0 OR out_days[array_length(out_days, 1)] <> d THEN
                    out_days := out_days || d;
                END IF;
                IF coalesce(array_length(out_days, 1), 0) >= limit_n THEN
                    stop := true;
                    EXIT;
                END IF;
            END LOOP;
            EXIT WHEN stop;
            step := step + 1;
        END LOOP;
    END IF;

    RETURN out_days;
END;
$fn$;
