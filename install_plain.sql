-- lanque_portable 0.1.2 plain psql installer (no extension directory access needed; no superuser needed if you may CREATE in the database)
-- Usage: psql -X -d YOURDB -f install_plain.sql
-- Creates schema "lanque_portable" and creates the functions there directly (not registered as an extension).
-- To use another schema name, replace the identifier lanque_portable below (schema name only) before running.
\set ON_ERROR_STOP on
BEGIN;
CREATE SCHEMA IF NOT EXISTS lanque_portable;
SET LOCAL search_path = lanque_portable, pg_catalog;

-- ===== internal helpers (prefix lanque_portable_) =====
-- 0.1.1: reject +/-infinity scalar date / timestamptz inputs (and infinite dates inside holidays / makeup_days).
CREATE FUNCTION lanque_portable.lanque_portable_reject_inf_date(d date, fn_name text, arg text) RETURNS void LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
BEGIN
  IF d IS NOT NULL AND NOT isfinite(d) THEN
    RAISE EXCEPTION '%: infinite date is not supported (argument "%")', fn_name, arg
      USING ERRCODE = 'datetime_field_overflow',
            HINT = 'Pass a finite date instead of ''infinity'' or ''-infinity''.';
  END IF;
END $f$;
CREATE FUNCTION lanque_portable.lanque_portable_reject_inf_ts(ts timestamptz, fn_name text, arg text) RETURNS void LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
BEGIN
  IF ts IS NOT NULL AND NOT isfinite(ts) THEN
    RAISE EXCEPTION '%: infinite timestamp is not supported (argument "%")', fn_name, arg
      USING ERRCODE = 'datetime_field_overflow',
            HINT = 'Pass a finite timestamp instead of ''infinity'' or ''-infinity''.';
  END IF;
END $f$;
CREATE FUNCTION lanque_portable.lanque_portable_reject_inf_darr(a date[], fn_name text, arg text) RETURNS void LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
BEGIN
  IF a IS NOT NULL AND EXISTS (SELECT 1 FROM unnest(a) x WHERE x IS NOT NULL AND NOT isfinite(x)) THEN
    RAISE EXCEPTION '%: infinite date is not supported (argument "%")', fn_name, arg
      USING ERRCODE = 'datetime_field_overflow',
            HINT = 'Remove ''infinity'' or ''-infinity'' from the holiday/makeup-day array.';
  END IF;
END $f$;
CREATE FUNCTION lanque_portable.lanque_portable_reject_inf_cal(holidays date[], makeup_days date[], fn_name text) RETURNS void LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
BEGIN
  PERFORM lanque_portable.lanque_portable_reject_inf_darr(holidays, fn_name, 'holidays');
  PERFORM lanque_portable.lanque_portable_reject_inf_darr(makeup_days, fn_name, 'makeup_days');
END $f$;
-- 0.1.2: NULL arguments that are not allowed raise SQLSTATE 22004 (null_value_not_allowed)
-- with the message `<function_name>: argument "<param>" must not be NULL` (same as Rust lanque 0.1.2).
CREATE FUNCTION lanque_portable.lanque_portable_null_arg(fn_name text, arg_name text) RETURNS void LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
BEGIN
  RAISE EXCEPTION '%: argument "%" must not be NULL', fn_name, arg_name
    USING ERRCODE = '22004';
END $f$;
CREATE FUNCTION lanque_portable.lanque_portable_d2i(d date) RETURNS int LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT AS $f$
  SELECT CASE WHEN d = 'infinity'::date THEN 2147483647 WHEN d = '-infinity'::date THEN (-2147483647 - 1) ELSE (d - DATE '2000-01-01') END
$f$;
CREATE FUNCTION lanque_portable.lanque_portable_i2d(i int) RETURNS date LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE STRICT AS $f$
BEGIN
  IF i = 2147483647 THEN RETURN 'infinity'::date; END IF;
  IF i = (-2147483647 - 1) THEN RETURN '-infinity'::date; END IF;
  RETURN DATE '2000-01-01' + i;
END $f$;
CREATE FUNCTION lanque_portable.lanque_portable_darr(a date[]) RETURNS int[] LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $f$
  SELECT coalesce(array_agg(lanque_portable.lanque_portable_d2i(x)), '{}'::int[]) FROM unnest(a) x WHERE x IS NOT NULL
$f$;
CREATE FUNCTION lanque_portable.lanque_portable_wd(d int) RETURNS int LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT AS $f$
  SELECT (((d::bigint + 5) % 7 + 7) % 7)::int
$f$;
CREATE FUNCTION lanque_portable.lanque_portable_is_bd(d int, h int[], m int[]) RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $f$
  SELECT CASE WHEN d = ANY(h) THEN false WHEN d = ANY(m) THEN true ELSE lanque_portable.lanque_portable_wd(d) < 5 END
$f$;
CREATE FUNCTION lanque_portable.lanque_portable_bd_between(s int, e int, h int[], m int[]) RETURNS int LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
DECLARE total bigint; fw bigint; rem int; cnt bigint; swd int; i int; idx int; x int;
BEGIN
  IF s > e THEN RETURN -lanque_portable.lanque_portable_bd_between(e, s, h, m); END IF;
  total := e::bigint - s::bigint + 1;
  fw := total / 7; rem := (total % 7)::int;
  cnt := fw * 5;
  swd := lanque_portable.lanque_portable_wd(s);
  FOR i IN 0..rem - 1 LOOP
    IF (swd + i) % 7 < 5 THEN cnt := cnt + 1; END IF;
  END LOOP;
  IF h IS NOT NULL THEN
    FOR idx IN 1..coalesce(array_length(h, 1), 0) LOOP
      x := h[idx];
      IF x >= s AND x <= e AND lanque_portable.lanque_portable_wd(x) < 5 AND NOT (x = ANY(h[1:idx-1])) THEN cnt := cnt - 1; END IF;
    END LOOP;
  END IF;
  IF m IS NOT NULL THEN
    FOR idx IN 1..coalesce(array_length(m, 1), 0) LOOP
      x := m[idx];
      IF x >= s AND x <= e AND lanque_portable.lanque_portable_wd(x) >= 5 AND NOT (x = ANY(h)) AND NOT (x = ANY(m[1:idx-1])) THEN cnt := cnt + 1; END IF;
    END LOOP;
  END IF;
  RETURN cnt::int;
END $f$;
CREATE FUNCTION lanque_portable.lanque_portable_tw_holidays_unchecked(year int) RETURNS date[] LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $f$
  SELECT CASE year
    WHEN 2024 THEN ARRAY[DATE '2024-01-01',DATE '2024-02-08',DATE '2024-02-09',DATE '2024-02-10',DATE '2024-02-11',DATE '2024-02-12',DATE '2024-02-13',DATE '2024-02-14',DATE '2024-02-28',DATE '2024-04-04',DATE '2024-04-05',DATE '2024-06-10',DATE '2024-09-17',DATE '2024-10-10']::date[]
    WHEN 2025 THEN ARRAY[DATE '2025-01-01',DATE '2025-01-25',DATE '2025-01-26',DATE '2025-01-27',DATE '2025-01-28',DATE '2025-01-29',DATE '2025-01-30',DATE '2025-01-31',DATE '2025-02-01',DATE '2025-02-02',DATE '2025-02-28',DATE '2025-04-03',DATE '2025-04-04',DATE '2025-05-30',DATE '2025-05-31',DATE '2025-10-06',DATE '2025-10-10']::date[]
    WHEN 2026 THEN ARRAY[DATE '2026-01-01',DATE '2026-02-16',DATE '2026-02-17',DATE '2026-02-18',DATE '2026-02-19',DATE '2026-02-20',DATE '2026-02-27',DATE '2026-02-28',DATE '2026-04-03',DATE '2026-04-04',DATE '2026-04-05',DATE '2026-04-06',DATE '2026-05-01',DATE '2026-06-19',DATE '2026-09-25',DATE '2026-09-28',DATE '2026-10-09',DATE '2026-10-10',DATE '2026-10-26',DATE '2026-12-25']::date[]
    WHEN 2027 THEN ARRAY[DATE '2027-01-01',DATE '2027-02-05',DATE '2027-02-06',DATE '2027-02-07',DATE '2027-02-08',DATE '2027-02-09',DATE '2027-02-28',DATE '2027-03-01',DATE '2027-04-04',DATE '2027-04-05',DATE '2027-05-01',DATE '2027-06-09',DATE '2027-09-15',DATE '2027-09-28',DATE '2027-10-10',DATE '2027-10-11',DATE '2027-10-25',DATE '2027-12-25']::date[]
    ELSE '{}'::date[] END
$f$;
CREATE FUNCTION lanque_portable.lanque_portable_tw_makeups_unchecked(year int) RETURNS date[] LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $f$
  SELECT CASE year
    WHEN 2024 THEN ARRAY[DATE '2024-02-17']::date[]
    WHEN 2025 THEN ARRAY[DATE '2025-02-08']::date[]
    WHEN 2026 THEN '{}'::date[]
    WHEN 2027 THEN '{}'::date[]
    ELSE '{}'::date[] END
$f$;
CREATE FUNCTION lanque_portable.lanque_portable_t_us(t time) RETURNS bigint LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT AS $f$
  SELECT CASE WHEN t = TIME '24:00:00' THEN 0::bigint ELSE (extract(epoch FROM t) * 1000000)::bigint END
$f$;
CREATE TABLE lanque_portable.lanque_portable_tz (tz_name text PRIMARY KEY, pg_name text NOT NULL, fixed_off_sec int);
INSERT INTO lanque_portable.lanque_portable_tz (tz_name, pg_name, fixed_off_sec) VALUES
  ('Africa/Abidjan','Africa/Abidjan',NULL),
  ('Africa/Accra','Africa/Accra',NULL),
  ('Africa/Addis_Ababa','Africa/Addis_Ababa',NULL),
  ('Africa/Algiers','Africa/Algiers',NULL),
  ('Africa/Asmara','Africa/Asmara',NULL),
  ('Africa/Asmera','Africa/Asmara',NULL),
  ('Africa/Bamako','Africa/Bamako',NULL),
  ('Africa/Bangui','Africa/Bangui',NULL),
  ('Africa/Banjul','Africa/Banjul',NULL),
  ('Africa/Bissau','Africa/Bissau',NULL),
  ('Africa/Blantyre','Africa/Blantyre',NULL),
  ('Africa/Brazzaville','Africa/Brazzaville',NULL),
  ('Africa/Bujumbura','Africa/Bujumbura',NULL),
  ('Africa/Cairo','Africa/Cairo',NULL),
  ('Africa/Casablanca','Africa/Casablanca',NULL),
  ('Africa/Ceuta','Africa/Ceuta',NULL),
  ('Africa/Conakry','Africa/Conakry',NULL),
  ('Africa/Dakar','Africa/Dakar',NULL),
  ('Africa/Dar_es_Salaam','Africa/Dar_es_Salaam',NULL),
  ('Africa/Djibouti','Africa/Djibouti',NULL),
  ('Africa/Douala','Africa/Douala',NULL),
  ('Africa/El_Aaiun','Africa/El_Aaiun',NULL),
  ('Africa/Freetown','Africa/Freetown',NULL),
  ('Africa/Gaborone','Africa/Gaborone',NULL),
  ('Africa/Harare','Africa/Harare',NULL),
  ('Africa/Johannesburg','Africa/Johannesburg',NULL),
  ('Africa/Juba','Africa/Juba',NULL),
  ('Africa/Kampala','Africa/Kampala',NULL),
  ('Africa/Khartoum','Africa/Khartoum',NULL),
  ('Africa/Kigali','Africa/Kigali',NULL),
  ('Africa/Kinshasa','Africa/Kinshasa',NULL),
  ('Africa/Lagos','Africa/Lagos',NULL),
  ('Africa/Libreville','Africa/Libreville',NULL),
  ('Africa/Lome','Africa/Lome',NULL),
  ('Africa/Luanda','Africa/Luanda',NULL),
  ('Africa/Lubumbashi','Africa/Lubumbashi',NULL),
  ('Africa/Lusaka','Africa/Lusaka',NULL),
  ('Africa/Malabo','Africa/Malabo',NULL),
  ('Africa/Maputo','Africa/Maputo',NULL),
  ('Africa/Maseru','Africa/Maseru',NULL),
  ('Africa/Mbabane','Africa/Mbabane',NULL),
  ('Africa/Mogadishu','Africa/Mogadishu',NULL),
  ('Africa/Monrovia','Africa/Monrovia',NULL),
  ('Africa/Nairobi','Africa/Nairobi',NULL),
  ('Africa/Ndjamena','Africa/Ndjamena',NULL),
  ('Africa/Niamey','Africa/Niamey',NULL),
  ('Africa/Nouakchott','Africa/Nouakchott',NULL),
  ('Africa/Ouagadougou','Africa/Ouagadougou',NULL),
  ('Africa/Porto-Novo','Africa/Porto-Novo',NULL),
  ('Africa/Sao_Tome','Africa/Sao_Tome',NULL),
  ('Africa/Timbuktu','Africa/Timbuktu',NULL),
  ('Africa/Tripoli','Africa/Tripoli',NULL),
  ('Africa/Tunis','Africa/Tunis',NULL),
  ('Africa/Windhoek','Africa/Windhoek',NULL),
  ('America/Adak','America/Adak',NULL),
  ('America/Anchorage','America/Anchorage',NULL),
  ('America/Anguilla','America/Anguilla',NULL),
  ('America/Antigua','America/Antigua',NULL),
  ('America/Araguaina','America/Araguaina',NULL),
  ('America/Argentina/Buenos_Aires','America/Argentina/Buenos_Aires',NULL),
  ('America/Argentina/Catamarca','America/Argentina/Catamarca',NULL),
  ('America/Argentina/ComodRivadavia','America/Argentina/Catamarca',NULL),
  ('America/Argentina/Cordoba','America/Argentina/Cordoba',NULL),
  ('America/Argentina/Jujuy','America/Argentina/Jujuy',NULL),
  ('America/Argentina/La_Rioja','America/Argentina/La_Rioja',NULL),
  ('America/Argentina/Mendoza','America/Argentina/Mendoza',NULL),
  ('America/Argentina/Rio_Gallegos','America/Argentina/Rio_Gallegos',NULL),
  ('America/Argentina/Salta','America/Argentina/Salta',NULL),
  ('America/Argentina/San_Juan','America/Argentina/San_Juan',NULL),
  ('America/Argentina/San_Luis','America/Argentina/San_Luis',NULL),
  ('America/Argentina/Tucuman','America/Argentina/Tucuman',NULL),
  ('America/Argentina/Ushuaia','America/Argentina/Ushuaia',NULL),
  ('America/Aruba','America/Aruba',NULL),
  ('America/Asuncion','America/Asuncion',NULL),
  ('America/Atikokan','America/Atikokan',NULL),
  ('America/Atka','America/Atka',NULL),
  ('America/Bahia','America/Bahia',NULL),
  ('America/Bahia_Banderas','America/Bahia_Banderas',NULL),
  ('America/Barbados','America/Barbados',NULL),
  ('America/Belem','America/Belem',NULL),
  ('America/Belize','America/Belize',NULL),
  ('America/Blanc-Sablon','America/Blanc-Sablon',NULL),
  ('America/Boa_Vista','America/Boa_Vista',NULL),
  ('America/Bogota','America/Bogota',NULL),
  ('America/Boise','America/Boise',NULL),
  ('America/Buenos_Aires','America/Argentina/Buenos_Aires',NULL),
  ('America/Cambridge_Bay','America/Cambridge_Bay',NULL),
  ('America/Campo_Grande','America/Campo_Grande',NULL),
  ('America/Cancun','America/Cancun',NULL),
  ('America/Caracas','America/Caracas',NULL),
  ('America/Catamarca','America/Argentina/Catamarca',NULL),
  ('America/Cayenne','America/Cayenne',NULL),
  ('America/Cayman','America/Cayman',NULL),
  ('America/Chicago','America/Chicago',NULL),
  ('America/Chihuahua','America/Chihuahua',NULL),
  ('America/Ciudad_Juarez','America/Ciudad_Juarez',NULL),
  ('America/Coral_Harbour','America/Coral_Harbour',NULL),
  ('America/Cordoba','America/Argentina/Cordoba',NULL),
  ('America/Costa_Rica','America/Costa_Rica',NULL),
  ('America/Coyhaique','America/Coyhaique',NULL),
  ('America/Creston','America/Creston',NULL),
  ('America/Cuiaba','America/Cuiaba',NULL),
  ('America/Curacao','America/Curacao',NULL),
  ('America/Danmarkshavn','America/Danmarkshavn',NULL),
  ('America/Dawson','America/Dawson',NULL),
  ('America/Dawson_Creek','America/Dawson_Creek',NULL),
  ('America/Denver','America/Denver',NULL),
  ('America/Detroit','America/Detroit',NULL),
  ('America/Dominica','America/Dominica',NULL),
  ('America/Edmonton','America/Edmonton',NULL),
  ('America/Eirunepe','America/Eirunepe',NULL),
  ('America/El_Salvador','America/El_Salvador',NULL),
  ('America/Ensenada','America/Ensenada',NULL),
  ('America/Fort_Nelson','America/Fort_Nelson',NULL),
  ('America/Fort_Wayne','America/Indiana/Indianapolis',NULL),
  ('America/Fortaleza','America/Fortaleza',NULL),
  ('America/Glace_Bay','America/Glace_Bay',NULL),
  ('America/Godthab','America/Nuuk',NULL),
  ('America/Goose_Bay','America/Goose_Bay',NULL),
  ('America/Grand_Turk','America/Grand_Turk',NULL),
  ('America/Grenada','America/Grenada',NULL),
  ('America/Guadeloupe','America/Guadeloupe',NULL),
  ('America/Guatemala','America/Guatemala',NULL),
  ('America/Guayaquil','America/Guayaquil',NULL),
  ('America/Guyana','America/Guyana',NULL),
  ('America/Halifax','America/Halifax',NULL),
  ('America/Havana','America/Havana',NULL),
  ('America/Hermosillo','America/Hermosillo',NULL),
  ('America/Indiana/Indianapolis','America/Indiana/Indianapolis',NULL),
  ('America/Indiana/Knox','America/Indiana/Knox',NULL),
  ('America/Indiana/Marengo','America/Indiana/Marengo',NULL),
  ('America/Indiana/Petersburg','America/Indiana/Petersburg',NULL),
  ('America/Indiana/Tell_City','America/Indiana/Tell_City',NULL),
  ('America/Indiana/Vevay','America/Indiana/Vevay',NULL),
  ('America/Indiana/Vincennes','America/Indiana/Vincennes',NULL),
  ('America/Indiana/Winamac','America/Indiana/Winamac',NULL),
  ('America/Indianapolis','America/Indiana/Indianapolis',NULL),
  ('America/Inuvik','America/Inuvik',NULL),
  ('America/Iqaluit','America/Iqaluit',NULL),
  ('America/Jamaica','America/Jamaica',NULL),
  ('America/Jujuy','America/Argentina/Jujuy',NULL),
  ('America/Juneau','America/Juneau',NULL),
  ('America/Kentucky/Louisville','America/Kentucky/Louisville',NULL),
  ('America/Kentucky/Monticello','America/Kentucky/Monticello',NULL),
  ('America/Knox_IN','America/Indiana/Knox',NULL),
  ('America/Kralendijk','America/Kralendijk',NULL),
  ('America/La_Paz','America/La_Paz',NULL),
  ('America/Lima','America/Lima',NULL),
  ('America/Los_Angeles','America/Los_Angeles',NULL),
  ('America/Louisville','America/Kentucky/Louisville',NULL),
  ('America/Lower_Princes','America/Lower_Princes',NULL),
  ('America/Maceio','America/Maceio',NULL),
  ('America/Managua','America/Managua',NULL),
  ('America/Manaus','America/Manaus',NULL),
  ('America/Marigot','America/Marigot',NULL),
  ('America/Martinique','America/Martinique',NULL),
  ('America/Matamoros','America/Matamoros',NULL),
  ('America/Mazatlan','America/Mazatlan',NULL),
  ('America/Mendoza','America/Argentina/Mendoza',NULL),
  ('America/Menominee','America/Menominee',NULL),
  ('America/Merida','America/Merida',NULL),
  ('America/Metlakatla','America/Metlakatla',NULL),
  ('America/Mexico_City','America/Mexico_City',NULL),
  ('America/Miquelon','America/Miquelon',NULL),
  ('America/Moncton','America/Moncton',NULL),
  ('America/Monterrey','America/Monterrey',NULL),
  ('America/Montevideo','America/Montevideo',NULL),
  ('America/Montreal','America/Montreal',NULL),
  ('America/Montserrat','America/Montserrat',NULL),
  ('America/Nassau','America/Nassau',NULL),
  ('America/New_York','America/New_York',NULL),
  ('America/Nipigon','America/Nipigon',NULL),
  ('America/Nome','America/Nome',NULL),
  ('America/Noronha','America/Noronha',NULL),
  ('America/North_Dakota/Beulah','America/North_Dakota/Beulah',NULL),
  ('America/North_Dakota/Center','America/North_Dakota/Center',NULL),
  ('America/North_Dakota/New_Salem','America/North_Dakota/New_Salem',NULL),
  ('America/Nuuk','America/Nuuk',NULL),
  ('America/Ojinaga','America/Ojinaga',NULL),
  ('America/Panama','America/Panama',NULL),
  ('America/Pangnirtung','America/Pangnirtung',NULL),
  ('America/Paramaribo','America/Paramaribo',NULL),
  ('America/Phoenix','America/Phoenix',NULL),
  ('America/Port-au-Prince','America/Port-au-Prince',NULL),
  ('America/Port_of_Spain','America/Port_of_Spain',NULL),
  ('America/Porto_Acre','America/Porto_Acre',NULL),
  ('America/Porto_Velho','America/Porto_Velho',NULL),
  ('America/Puerto_Rico','America/Puerto_Rico',NULL),
  ('America/Punta_Arenas','America/Punta_Arenas',NULL),
  ('America/Rainy_River','America/Rainy_River',NULL),
  ('America/Rankin_Inlet','America/Rankin_Inlet',NULL),
  ('America/Recife','America/Recife',NULL),
  ('America/Regina','America/Regina',NULL),
  ('America/Resolute','America/Resolute',NULL),
  ('America/Rio_Branco','America/Rio_Branco',NULL),
  ('America/Rosario','America/Argentina/Cordoba',NULL),
  ('America/Santa_Isabel','America/Santa_Isabel',NULL),
  ('America/Santarem','America/Santarem',NULL),
  ('America/Santiago','America/Santiago',NULL),
  ('America/Santo_Domingo','America/Santo_Domingo',NULL),
  ('America/Sao_Paulo','America/Sao_Paulo',NULL),
  ('America/Scoresbysund','America/Scoresbysund',NULL),
  ('America/Shiprock','America/Shiprock',NULL),
  ('America/Sitka','America/Sitka',NULL),
  ('America/St_Barthelemy','America/St_Barthelemy',NULL),
  ('America/St_Johns','America/St_Johns',NULL),
  ('America/St_Kitts','America/St_Kitts',NULL),
  ('America/St_Lucia','America/St_Lucia',NULL),
  ('America/St_Thomas','America/St_Thomas',NULL),
  ('America/St_Vincent','America/St_Vincent',NULL),
  ('America/Swift_Current','America/Swift_Current',NULL),
  ('America/Tegucigalpa','America/Tegucigalpa',NULL),
  ('America/Thule','America/Thule',NULL),
  ('America/Thunder_Bay','America/Thunder_Bay',NULL),
  ('America/Tijuana','America/Tijuana',NULL),
  ('America/Toronto','America/Toronto',NULL),
  ('America/Tortola','America/Tortola',NULL),
  ('America/Vancouver','America/Vancouver',NULL),
  ('America/Virgin','America/Virgin',NULL),
  ('America/Whitehorse','America/Whitehorse',NULL),
  ('America/Winnipeg','America/Winnipeg',NULL),
  ('America/Yakutat','America/Yakutat',NULL),
  ('America/Yellowknife','America/Yellowknife',NULL),
  ('Antarctica/Casey','Antarctica/Casey',NULL),
  ('Antarctica/Davis','Antarctica/Davis',NULL),
  ('Antarctica/DumontDUrville','Antarctica/DumontDUrville',NULL),
  ('Antarctica/Macquarie','Antarctica/Macquarie',NULL),
  ('Antarctica/Mawson','Antarctica/Mawson',NULL),
  ('Antarctica/McMurdo','Antarctica/McMurdo',NULL),
  ('Antarctica/Palmer','Antarctica/Palmer',NULL),
  ('Antarctica/Rothera','Antarctica/Rothera',NULL),
  ('Antarctica/South_Pole','Antarctica/McMurdo',NULL),
  ('Antarctica/Syowa','Antarctica/Syowa',NULL),
  ('Antarctica/Troll','Antarctica/Troll',NULL),
  ('Antarctica/Vostok','Antarctica/Vostok',NULL),
  ('Arctic/Longyearbyen','Arctic/Longyearbyen',NULL),
  ('Asia/Aden','Asia/Aden',NULL),
  ('Asia/Almaty','Asia/Almaty',NULL),
  ('Asia/Amman','Asia/Amman',NULL),
  ('Asia/Anadyr','Asia/Anadyr',NULL),
  ('Asia/Aqtau','Asia/Aqtau',NULL),
  ('Asia/Aqtobe','Asia/Aqtobe',NULL),
  ('Asia/Ashgabat','Asia/Ashgabat',NULL),
  ('Asia/Ashkhabad','Asia/Ashgabat',NULL),
  ('Asia/Atyrau','Asia/Atyrau',NULL),
  ('Asia/Baghdad','Asia/Baghdad',NULL),
  ('Asia/Bahrain','Asia/Bahrain',NULL),
  ('Asia/Baku','Asia/Baku',NULL),
  ('Asia/Bangkok','Asia/Bangkok',25200),
  ('Asia/Barnaul','Asia/Barnaul',NULL),
  ('Asia/Beirut','Asia/Beirut',NULL),
  ('Asia/Bishkek','Asia/Bishkek',NULL),
  ('Asia/Brunei','Asia/Brunei',NULL),
  ('Asia/Calcutta','Asia/Kolkata',NULL),
  ('Asia/Chita','Asia/Chita',NULL),
  ('Asia/Choibalsan','Asia/Ulaanbaatar',NULL),
  ('Asia/Chongqing','Asia/Chongqing',NULL),
  ('Asia/Chungking','Asia/Shanghai',NULL),
  ('Asia/Colombo','Asia/Colombo',NULL),
  ('Asia/Dacca','Asia/Dhaka',NULL),
  ('Asia/Damascus','Asia/Damascus',NULL),
  ('Asia/Dhaka','Asia/Dhaka',NULL),
  ('Asia/Dili','Asia/Dili',NULL),
  ('Asia/Dubai','Asia/Dubai',NULL),
  ('Asia/Dushanbe','Asia/Dushanbe',NULL),
  ('Asia/Famagusta','Asia/Famagusta',NULL),
  ('Asia/Gaza','Asia/Gaza',NULL),
  ('Asia/Harbin','Asia/Harbin',NULL),
  ('Asia/Hebron','Asia/Hebron',NULL),
  ('Asia/Ho_Chi_Minh','Asia/Ho_Chi_Minh',25200),
  ('Asia/Hong_Kong','Asia/Hong_Kong',28800),
  ('Asia/Hovd','Asia/Hovd',NULL),
  ('Asia/Irkutsk','Asia/Irkutsk',NULL),
  ('Asia/Istanbul','Asia/Istanbul',NULL),
  ('Asia/Jakarta','Asia/Jakarta',25200),
  ('Asia/Jayapura','Asia/Jayapura',NULL),
  ('Asia/Jerusalem','Asia/Jerusalem',NULL),
  ('Asia/Kabul','Asia/Kabul',NULL),
  ('Asia/Kamchatka','Asia/Kamchatka',NULL),
  ('Asia/Karachi','Asia/Karachi',NULL),
  ('Asia/Kashgar','Asia/Kashgar',NULL),
  ('Asia/Kathmandu','Asia/Kathmandu',NULL),
  ('Asia/Katmandu','Asia/Kathmandu',NULL),
  ('Asia/Khandyga','Asia/Khandyga',NULL),
  ('Asia/Kolkata','Asia/Kolkata',19800),
  ('Asia/Krasnoyarsk','Asia/Krasnoyarsk',NULL),
  ('Asia/Kuala_Lumpur','Asia/Kuala_Lumpur',NULL),
  ('Asia/Kuching','Asia/Kuching',NULL),
  ('Asia/Kuwait','Asia/Kuwait',NULL),
  ('Asia/Macao','Asia/Macau',NULL),
  ('Asia/Macau','Asia/Macau',NULL),
  ('Asia/Magadan','Asia/Magadan',NULL),
  ('Asia/Makassar','Asia/Makassar',NULL),
  ('Asia/Manila','Asia/Manila',28800),
  ('Asia/Muscat','Asia/Muscat',NULL),
  ('Asia/Nicosia','Asia/Nicosia',NULL),
  ('Asia/Novokuznetsk','Asia/Novokuznetsk',NULL),
  ('Asia/Novosibirsk','Asia/Novosibirsk',NULL),
  ('Asia/Omsk','Asia/Omsk',NULL),
  ('Asia/Oral','Asia/Oral',NULL),
  ('Asia/Phnom_Penh','Asia/Phnom_Penh',NULL),
  ('Asia/Pontianak','Asia/Pontianak',NULL),
  ('Asia/Pyongyang','Asia/Pyongyang',NULL),
  ('Asia/Qatar','Asia/Qatar',NULL),
  ('Asia/Qostanay','Asia/Qostanay',NULL),
  ('Asia/Qyzylorda','Asia/Qyzylorda',NULL),
  ('Asia/Rangoon','Asia/Yangon',NULL),
  ('Asia/Riyadh','Asia/Riyadh',NULL),
  ('Asia/Saigon','Asia/Ho_Chi_Minh',NULL),
  ('Asia/Sakhalin','Asia/Sakhalin',NULL),
  ('Asia/Samarkand','Asia/Samarkand',NULL),
  ('Asia/Seoul','Asia/Seoul',32400),
  ('Asia/Shanghai','Asia/Shanghai',28800),
  ('Asia/Singapore','Asia/Singapore',28800),
  ('Asia/Srednekolymsk','Asia/Srednekolymsk',NULL),
  ('Asia/Taipei','Asia/Taipei',28800),
  ('Asia/Tashkent','Asia/Tashkent',NULL),
  ('Asia/Tbilisi','Asia/Tbilisi',NULL),
  ('Asia/Tehran','Asia/Tehran',NULL),
  ('Asia/Tel_Aviv','Asia/Tel_Aviv',NULL),
  ('Asia/Thimbu','Asia/Thimphu',NULL),
  ('Asia/Thimphu','Asia/Thimphu',NULL),
  ('Asia/Tokyo','Asia/Tokyo',32400),
  ('Asia/Tomsk','Asia/Tomsk',NULL),
  ('Asia/Ujung_Pandang','Asia/Makassar',NULL),
  ('Asia/Ulaanbaatar','Asia/Ulaanbaatar',NULL),
  ('Asia/Ulan_Bator','Asia/Ulaanbaatar',NULL),
  ('Asia/Urumqi','Asia/Urumqi',NULL),
  ('Asia/Ust-Nera','Asia/Ust-Nera',NULL),
  ('Asia/Vientiane','Asia/Vientiane',NULL),
  ('Asia/Vladivostok','Asia/Vladivostok',NULL),
  ('Asia/Yakutsk','Asia/Yakutsk',NULL),
  ('Asia/Yangon','Asia/Yangon',NULL),
  ('Asia/Yekaterinburg','Asia/Yekaterinburg',NULL),
  ('Asia/Yerevan','Asia/Yerevan',NULL),
  ('Atlantic/Azores','Atlantic/Azores',NULL),
  ('Atlantic/Bermuda','Atlantic/Bermuda',NULL),
  ('Atlantic/Canary','Atlantic/Canary',NULL),
  ('Atlantic/Cape_Verde','Atlantic/Cape_Verde',NULL),
  ('Atlantic/Faeroe','Atlantic/Faroe',NULL),
  ('Atlantic/Faroe','Atlantic/Faroe',NULL),
  ('Atlantic/Jan_Mayen','Atlantic/Jan_Mayen',NULL),
  ('Atlantic/Madeira','Atlantic/Madeira',NULL),
  ('Atlantic/Reykjavik','Atlantic/Reykjavik',NULL),
  ('Atlantic/South_Georgia','Atlantic/South_Georgia',NULL),
  ('Atlantic/St_Helena','Atlantic/St_Helena',NULL),
  ('Atlantic/Stanley','Atlantic/Stanley',NULL),
  ('Australia/ACT','Australia/Sydney',NULL),
  ('Australia/Adelaide','Australia/Adelaide',NULL),
  ('Australia/Brisbane','Australia/Brisbane',NULL),
  ('Australia/Broken_Hill','Australia/Broken_Hill',NULL),
  ('Australia/Canberra','Australia/Canberra',NULL),
  ('Australia/Currie','Australia/Currie',NULL),
  ('Australia/Darwin','Australia/Darwin',NULL),
  ('Australia/Eucla','Australia/Eucla',NULL),
  ('Australia/Hobart','Australia/Hobart',NULL),
  ('Australia/LHI','Australia/Lord_Howe',NULL),
  ('Australia/Lindeman','Australia/Lindeman',NULL),
  ('Australia/Lord_Howe','Australia/Lord_Howe',NULL),
  ('Australia/Melbourne','Australia/Melbourne',NULL),
  ('Australia/NSW','Australia/Sydney',NULL),
  ('Australia/North','Australia/Darwin',NULL),
  ('Australia/Perth','Australia/Perth',NULL),
  ('Australia/Queensland','Australia/Brisbane',NULL),
  ('Australia/South','Australia/Adelaide',NULL),
  ('Australia/Sydney','Australia/Sydney',NULL),
  ('Australia/Tasmania','Australia/Hobart',NULL),
  ('Australia/Victoria','Australia/Melbourne',NULL),
  ('Australia/West','Australia/Perth',NULL),
  ('Australia/Yancowinna','Australia/Yancowinna',NULL),
  ('Brazil/Acre','America/Rio_Branco',NULL),
  ('Brazil/DeNoronha','America/Noronha',NULL),
  ('Brazil/East','America/Sao_Paulo',NULL),
  ('Brazil/West','America/Manaus',NULL),
  ('CET','CET',NULL),
  ('CST6CDT','America/Chicago',NULL),
  ('Canada/Atlantic','America/Halifax',NULL),
  ('Canada/Central','America/Winnipeg',NULL),
  ('Canada/Eastern','America/Toronto',NULL),
  ('Canada/Mountain','America/Edmonton',NULL),
  ('Canada/Newfoundland','America/St_Johns',NULL),
  ('Canada/Pacific','America/Vancouver',NULL),
  ('Canada/Saskatchewan','America/Regina',NULL),
  ('Canada/Yukon','America/Whitehorse',NULL),
  ('Chile/Continental','America/Santiago',NULL),
  ('Chile/EasterIsland','Pacific/Easter',NULL),
  ('Cuba','America/Havana',NULL),
  ('EET','EET',NULL),
  ('EST','EST',NULL),
  ('EST5EDT','America/New_York',NULL),
  ('Egypt','Africa/Cairo',NULL),
  ('Eire','Europe/Dublin',NULL),
  ('Etc/GMT','Etc/GMT',NULL),
  ('Etc/GMT+0','Etc/GMT+0',NULL),
  ('Etc/GMT+1','Etc/GMT+1',NULL),
  ('Etc/GMT+10','Etc/GMT+10',NULL),
  ('Etc/GMT+11','Etc/GMT+11',NULL),
  ('Etc/GMT+12','Etc/GMT+12',NULL),
  ('Etc/GMT+2','Etc/GMT+2',NULL),
  ('Etc/GMT+3','Etc/GMT+3',NULL),
  ('Etc/GMT+4','Etc/GMT+4',NULL),
  ('Etc/GMT+5','Etc/GMT+5',NULL),
  ('Etc/GMT+6','Etc/GMT+6',NULL),
  ('Etc/GMT+7','Etc/GMT+7',NULL),
  ('Etc/GMT+8','Etc/GMT+8',NULL),
  ('Etc/GMT+9','Etc/GMT+9',NULL),
  ('Etc/GMT-0','Etc/GMT-0',NULL),
  ('Etc/GMT-1','Etc/GMT-1',NULL),
  ('Etc/GMT-10','Etc/GMT-10',NULL),
  ('Etc/GMT-11','Etc/GMT-11',NULL),
  ('Etc/GMT-12','Etc/GMT-12',NULL),
  ('Etc/GMT-13','Etc/GMT-13',NULL),
  ('Etc/GMT-14','Etc/GMT-14',NULL),
  ('Etc/GMT-2','Etc/GMT-2',NULL),
  ('Etc/GMT-3','Etc/GMT-3',NULL),
  ('Etc/GMT-4','Etc/GMT-4',NULL),
  ('Etc/GMT-5','Etc/GMT-5',NULL),
  ('Etc/GMT-6','Etc/GMT-6',NULL),
  ('Etc/GMT-7','Etc/GMT-7',NULL),
  ('Etc/GMT-8','Etc/GMT-8',NULL),
  ('Etc/GMT-9','Etc/GMT-9',NULL),
  ('Etc/GMT0','Etc/GMT0',NULL),
  ('Etc/Greenwich','Etc/Greenwich',NULL),
  ('Etc/UCT','Etc/UCT',NULL),
  ('Etc/UTC','Etc/UTC',0),
  ('Etc/Universal','Etc/Universal',NULL),
  ('Etc/Zulu','Etc/Zulu',NULL),
  ('Europe/Amsterdam','Europe/Amsterdam',NULL),
  ('Europe/Andorra','Europe/Andorra',NULL),
  ('Europe/Astrakhan','Europe/Astrakhan',NULL),
  ('Europe/Athens','Europe/Athens',NULL),
  ('Europe/Belfast','Europe/Belfast',NULL),
  ('Europe/Belgrade','Europe/Belgrade',NULL),
  ('Europe/Berlin','Europe/Berlin',NULL),
  ('Europe/Bratislava','Europe/Bratislava',NULL),
  ('Europe/Brussels','Europe/Brussels',NULL),
  ('Europe/Bucharest','Europe/Bucharest',NULL),
  ('Europe/Budapest','Europe/Budapest',NULL),
  ('Europe/Busingen','Europe/Busingen',NULL),
  ('Europe/Chisinau','Europe/Chisinau',NULL),
  ('Europe/Copenhagen','Europe/Copenhagen',NULL),
  ('Europe/Dublin','Europe/Dublin',NULL),
  ('Europe/Gibraltar','Europe/Gibraltar',NULL),
  ('Europe/Guernsey','Europe/Guernsey',NULL),
  ('Europe/Helsinki','Europe/Helsinki',NULL),
  ('Europe/Isle_of_Man','Europe/Isle_of_Man',NULL),
  ('Europe/Istanbul','Europe/Istanbul',NULL),
  ('Europe/Jersey','Europe/Jersey',NULL),
  ('Europe/Kaliningrad','Europe/Kaliningrad',NULL),
  ('Europe/Kiev','Europe/Kyiv',NULL),
  ('Europe/Kirov','Europe/Kirov',NULL),
  ('Europe/Kyiv','Europe/Kyiv',NULL),
  ('Europe/Lisbon','Europe/Lisbon',NULL),
  ('Europe/Ljubljana','Europe/Ljubljana',NULL),
  ('Europe/London','Europe/London',NULL),
  ('Europe/Luxembourg','Europe/Luxembourg',NULL),
  ('Europe/Madrid','Europe/Madrid',NULL),
  ('Europe/Malta','Europe/Malta',NULL),
  ('Europe/Mariehamn','Europe/Mariehamn',NULL),
  ('Europe/Minsk','Europe/Minsk',NULL),
  ('Europe/Monaco','Europe/Monaco',NULL),
  ('Europe/Moscow','Europe/Moscow',NULL),
  ('Europe/Nicosia','Europe/Nicosia',NULL),
  ('Europe/Oslo','Europe/Oslo',NULL),
  ('Europe/Paris','Europe/Paris',NULL),
  ('Europe/Podgorica','Europe/Podgorica',NULL),
  ('Europe/Prague','Europe/Prague',NULL),
  ('Europe/Riga','Europe/Riga',NULL),
  ('Europe/Rome','Europe/Rome',NULL),
  ('Europe/Samara','Europe/Samara',NULL),
  ('Europe/San_Marino','Europe/San_Marino',NULL),
  ('Europe/Sarajevo','Europe/Sarajevo',NULL),
  ('Europe/Saratov','Europe/Saratov',NULL),
  ('Europe/Simferopol','Europe/Simferopol',NULL),
  ('Europe/Skopje','Europe/Skopje',NULL),
  ('Europe/Sofia','Europe/Sofia',NULL),
  ('Europe/Stockholm','Europe/Stockholm',NULL),
  ('Europe/Tallinn','Europe/Tallinn',NULL),
  ('Europe/Tirane','Europe/Tirane',NULL),
  ('Europe/Tiraspol','Europe/Tiraspol',NULL),
  ('Europe/Ulyanovsk','Europe/Ulyanovsk',NULL),
  ('Europe/Uzhgorod','Europe/Kyiv',NULL),
  ('Europe/Vaduz','Europe/Vaduz',NULL),
  ('Europe/Vatican','Europe/Vatican',NULL),
  ('Europe/Vienna','Europe/Vienna',NULL),
  ('Europe/Vilnius','Europe/Vilnius',NULL),
  ('Europe/Volgograd','Europe/Volgograd',NULL),
  ('Europe/Warsaw','Europe/Warsaw',NULL),
  ('Europe/Zagreb','Europe/Zagreb',NULL),
  ('Europe/Zaporozhye','Europe/Kyiv',NULL),
  ('Europe/Zurich','Europe/Zurich',NULL),
  ('GB','Europe/London',NULL),
  ('GB-Eire','Europe/London',NULL),
  ('GMT','GMT',0),
  ('GMT+0','Etc/GMT',NULL),
  ('GMT-0','Etc/GMT',NULL),
  ('GMT0','Etc/GMT',NULL),
  ('Greenwich','Etc/GMT',NULL),
  ('HST','HST',NULL),
  ('Hongkong','Asia/Hong_Kong',NULL),
  ('Iceland','Atlantic/Reykjavik',NULL),
  ('Indian/Antananarivo','Indian/Antananarivo',NULL),
  ('Indian/Chagos','Indian/Chagos',NULL),
  ('Indian/Christmas','Indian/Christmas',NULL),
  ('Indian/Cocos','Indian/Cocos',NULL),
  ('Indian/Comoro','Indian/Comoro',NULL),
  ('Indian/Kerguelen','Indian/Kerguelen',NULL),
  ('Indian/Mahe','Indian/Mahe',NULL),
  ('Indian/Maldives','Indian/Maldives',NULL),
  ('Indian/Mauritius','Indian/Mauritius',NULL),
  ('Indian/Mayotte','Indian/Mayotte',NULL),
  ('Indian/Reunion','Indian/Reunion',NULL),
  ('Iran','Asia/Tehran',NULL),
  ('Israel','Asia/Jerusalem',NULL),
  ('Jamaica','America/Jamaica',NULL),
  ('Japan','Asia/Tokyo',NULL),
  ('Kwajalein','Pacific/Kwajalein',NULL),
  ('Libya','Africa/Tripoli',NULL),
  ('MET','MET',NULL),
  ('MST','MST',NULL),
  ('MST7MDT','America/Denver',NULL),
  ('Mexico/BajaNorte','America/Tijuana',NULL),
  ('Mexico/BajaSur','America/Mazatlan',NULL),
  ('Mexico/General','America/Mexico_City',NULL),
  ('NZ','Pacific/Auckland',NULL),
  ('NZ-CHAT','Pacific/Chatham',NULL),
  ('Navajo','America/Denver',NULL),
  ('PRC','Asia/Shanghai',NULL),
  ('PST8PDT','America/Los_Angeles',NULL),
  ('Pacific/Apia','Pacific/Apia',NULL),
  ('Pacific/Auckland','Pacific/Auckland',NULL),
  ('Pacific/Bougainville','Pacific/Bougainville',NULL),
  ('Pacific/Chatham','Pacific/Chatham',NULL),
  ('Pacific/Chuuk','Pacific/Chuuk',NULL),
  ('Pacific/Easter','Pacific/Easter',NULL),
  ('Pacific/Efate','Pacific/Efate',NULL),
  ('Pacific/Enderbury','Pacific/Kanton',NULL),
  ('Pacific/Fakaofo','Pacific/Fakaofo',NULL),
  ('Pacific/Fiji','Pacific/Fiji',NULL),
  ('Pacific/Funafuti','Pacific/Funafuti',NULL),
  ('Pacific/Galapagos','Pacific/Galapagos',NULL),
  ('Pacific/Gambier','Pacific/Gambier',NULL),
  ('Pacific/Guadalcanal','Pacific/Guadalcanal',NULL),
  ('Pacific/Guam','Pacific/Guam',NULL),
  ('Pacific/Honolulu','Pacific/Honolulu',NULL),
  ('Pacific/Johnston','Pacific/Johnston',NULL),
  ('Pacific/Kanton','Pacific/Kanton',NULL),
  ('Pacific/Kiritimati','Pacific/Kiritimati',NULL),
  ('Pacific/Kosrae','Pacific/Kosrae',NULL),
  ('Pacific/Kwajalein','Pacific/Kwajalein',NULL),
  ('Pacific/Majuro','Pacific/Majuro',NULL),
  ('Pacific/Marquesas','Pacific/Marquesas',NULL),
  ('Pacific/Midway','Pacific/Midway',NULL),
  ('Pacific/Nauru','Pacific/Nauru',NULL),
  ('Pacific/Niue','Pacific/Niue',NULL),
  ('Pacific/Norfolk','Pacific/Norfolk',NULL),
  ('Pacific/Noumea','Pacific/Noumea',NULL),
  ('Pacific/Pago_Pago','Pacific/Pago_Pago',NULL),
  ('Pacific/Palau','Pacific/Palau',NULL),
  ('Pacific/Pitcairn','Pacific/Pitcairn',NULL),
  ('Pacific/Pohnpei','Pacific/Pohnpei',NULL),
  ('Pacific/Ponape','Pacific/Pohnpei',NULL),
  ('Pacific/Port_Moresby','Pacific/Port_Moresby',NULL),
  ('Pacific/Rarotonga','Pacific/Rarotonga',NULL),
  ('Pacific/Saipan','Pacific/Saipan',NULL),
  ('Pacific/Samoa','Pacific/Samoa',NULL),
  ('Pacific/Tahiti','Pacific/Tahiti',NULL),
  ('Pacific/Tarawa','Pacific/Tarawa',NULL),
  ('Pacific/Tongatapu','Pacific/Tongatapu',NULL),
  ('Pacific/Truk','Pacific/Chuuk',NULL),
  ('Pacific/Wake','Pacific/Wake',NULL),
  ('Pacific/Wallis','Pacific/Wallis',NULL),
  ('Pacific/Yap','Pacific/Yap',NULL),
  ('Poland','Europe/Warsaw',NULL),
  ('Portugal','Europe/Lisbon',NULL),
  ('ROC','Asia/Taipei',NULL),
  ('ROK','Asia/Seoul',NULL),
  ('Singapore','Asia/Singapore',NULL),
  ('Turkey','Europe/Istanbul',NULL),
  ('UCT','UCT',NULL),
  ('US/Alaska','America/Anchorage',NULL),
  ('US/Aleutian','America/Adak',NULL),
  ('US/Arizona','America/Phoenix',NULL),
  ('US/Central','America/Chicago',NULL),
  ('US/East-Indiana','America/Indiana/Indianapolis',NULL),
  ('US/Eastern','America/New_York',NULL),
  ('US/Hawaii','Pacific/Honolulu',NULL),
  ('US/Indiana-Starke','America/Indiana/Knox',NULL),
  ('US/Michigan','America/Detroit',NULL),
  ('US/Mountain','America/Denver',NULL),
  ('US/Pacific','America/Los_Angeles',NULL),
  ('US/Samoa','Pacific/Pago_Pago',NULL),
  ('UTC','UTC',0),
  ('Universal','Etc/UTC',NULL),
  ('W-SU','Europe/Moscow',NULL),
  ('WET','WET',NULL),
  ('Zulu','Etc/UTC',NULL);
CREATE FUNCTION lanque_portable.lanque_portable_tz(tz_name text, OUT pg_name text, OUT fixed_off_us bigint) LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
BEGIN
  SELECT t.pg_name, t.fixed_off_sec::bigint * 1000000 INTO pg_name, fixed_off_us FROM lanque_portable.lanque_portable_tz t WHERE t.tz_name = lanque_portable_tz.tz_name;
  IF NOT FOUND THEN RAISE EXCEPTION 'lanque: unknown timezone ''%''', tz_name; END IF;
END $f$;
CREATE FUNCTION lanque_portable.lanque_portable_ts_us(ts timestamptz) RETURNS bigint LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT AS $f$
  SELECT CASE WHEN ts = 'infinity'::timestamptz THEN 9223372036854775807
              WHEN ts = '-infinity'::timestamptz THEN (-9223372036854775807 - 1)
              ELSE ((extract(epoch FROM ts) - 946684800) * 1000000)::bigint END
$f$;
CREATE FUNCTION lanque_portable.lanque_portable_us_ts(us bigint) RETURNS timestamptz LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT AS $f$
  SELECT TIMESTAMPTZ '2000-01-01 00:00:00+00' + us * INTERVAL '1 microsecond'
$f$;
CREATE FUNCTION lanque_portable.lanque_portable_local_us(l timestamp, z text) RETURNS bigint LANGUAGE plpgsql STABLE PARALLEL SAFE STRICT AS $f$
DECLARE r bigint;
BEGIN
  SELECT min(lanque_portable.lanque_portable_ts_us(((l - o.off) AT TIME ZONE 'UTC'))) INTO r
  FROM (SELECT DISTINCT ((s AT TIME ZONE z) - (s AT TIME ZONE 'UTC')) AS off
        FROM unnest(ARRAY[(l AT TIME ZONE 'UTC') - INTERVAL '2 days', (l AT TIME ZONE 'UTC'), (l AT TIME ZONE 'UTC') + INTERVAL '2 days']) s) o
  WHERE (((l - o.off) AT TIME ZONE 'UTC') AT TIME ZONE z) = l;
  IF r IS NULL THEN r := lanque_portable.lanque_portable_ts_us(l AT TIME ZONE 'UTC'); END IF;
  RETURN r;
END $f$;
CREATE FUNCTION lanque_portable.lanque_portable_local_of(ts timestamptz, z text) RETURNS bigint LANGUAGE sql STABLE PARALLEL SAFE STRICT AS $f$
  SELECT lanque_portable.lanque_portable_ts_us((ts AT TIME ZONE z) AT TIME ZONE 'UTC')
$f$;
CREATE FUNCTION lanque_portable.lanque_portable_day_floor(x bigint) RETURNS bigint LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT AS $f$
  SELECT (x / 86400000000) - CASE WHEN x % 86400000000 < 0 THEN 1 ELSE 0 END
$f$;
CREATE FUNCTION lanque_portable.lanque_portable_segments(ws bigint, we bigint, ls bigint, le bigint) RETURNS bigint[] LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $f$
  SELECT CASE WHEN ws >= we THEN '{}'::bigint[]
              WHEN ls < le AND ls > ws AND le < we THEN ARRAY[ws, ls, le, we]
              ELSE ARRAY[ws, we] END
$f$;
CREATE FUNCTION lanque_portable.lanque_portable_sla_minutes_core(
    start_ts timestamptz, end_ts timestamptz, work_start time, work_end time, lunch_start time, lunch_end time,
    holidays date[], makeup_days date[], tz_name text) RETURNS float8 LANGUAGE plpgsql STABLE PARALLEL SAFE AS $f$
DECLARE
  s_us bigint; e_us bigint; ws bigint; we bigint; ls bigint; le bigint;
  h int[]; m int[]; z record; segs bigint[]; nseg int; full_day bigint := 0;
  total numeric := 0; k int; a bigint; b bigint; lo bigint; hi bigint;
  s_loc bigint; e_loc bigint; s_day bigint; e_day bigint; tod bigint;
  l_start timestamp; l_end timestamp; d date; dlast date; di int; w1 bigint; w2 bigint; base bigint;
BEGIN
  IF start_ts IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_minutes', 'start_ts'); END IF;
  IF end_ts IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_minutes', 'end_ts'); END IF;
  IF work_start IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_minutes', 'work_start'); END IF;
  IF work_end IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_minutes', 'work_end'); END IF;
  IF lunch_start IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_minutes', 'lunch_start'); END IF;
  IF lunch_end IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_minutes', 'lunch_end'); END IF;
  IF tz_name IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_minutes', 'tz_name'); END IF;
  PERFORM lanque_portable.lanque_portable_reject_inf_ts(start_ts, 'lanque_sla_minutes', 'start_ts');
  PERFORM lanque_portable.lanque_portable_reject_inf_ts(end_ts, 'lanque_sla_minutes', 'end_ts');
  PERFORM lanque_portable.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_sla_minutes');
  s_us := lanque_portable.lanque_portable_ts_us(start_ts); e_us := lanque_portable.lanque_portable_ts_us(end_ts);
  ws := lanque_portable.lanque_portable_t_us(work_start); we := lanque_portable.lanque_portable_t_us(work_end);
  ls := lanque_portable.lanque_portable_t_us(lunch_start); le := lanque_portable.lanque_portable_t_us(lunch_end);
  IF e_us <= s_us OR ws >= we THEN RETURN 0.0; END IF;
  h := lanque_portable.lanque_portable_darr(holidays); m := lanque_portable.lanque_portable_darr(makeup_days);
  SELECT * INTO z FROM lanque_portable.lanque_portable_tz(tz_name);
  segs := lanque_portable.lanque_portable_segments(ws, we, ls, le);
  nseg := coalesce(array_length(segs, 1), 0) / 2;
  FOR k IN 0..nseg - 1 LOOP full_day := full_day + segs[2*k + 2] - segs[2*k + 1]; END LOOP;

  IF z.fixed_off_us IS NOT NULL THEN
    s_loc := s_us + z.fixed_off_us; e_loc := e_us + z.fixed_off_us;
    s_day := lanque_portable.lanque_portable_day_floor(s_loc); e_day := lanque_portable.lanque_portable_day_floor(e_loc);
    IF s_day = e_day THEN
      IF lanque_portable.lanque_portable_is_bd(s_day::int, h, m) THEN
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
    IF lanque_portable.lanque_portable_is_bd(s_day::int, h, m) THEN
      tod := s_loc - s_day * 86400000000;
      FOR k IN 0..nseg - 1 LOOP
        a := segs[2*k + 1]; b := segs[2*k + 2];
        lo := CASE WHEN a > tod THEN a ELSE tod END;
        IF b > lo THEN total := total + (b - lo); END IF;
      END LOOP;
    END IF;
    IF e_day > s_day + 1 THEN
      total := total + lanque_portable.lanque_portable_bd_between((s_day + 1)::int, (e_day - 1)::int, h, m)::numeric * full_day;
    END IF;
    IF lanque_portable.lanque_portable_is_bd(e_day::int, h, m) THEN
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
    di := lanque_portable.lanque_portable_d2i(d);
    IF lanque_portable.lanque_portable_is_bd(di, h, m) THEN
      base := di::bigint * 86400000000;
      FOR k IN 0..nseg - 1 LOOP
        w1 := lanque_portable.lanque_portable_local_us(TIMESTAMP '2000-01-01' + (base + segs[2*k + 1]) * INTERVAL '1 microsecond', z.pg_name);
        w2 := lanque_portable.lanque_portable_local_us(TIMESTAMP '2000-01-01' + (base + segs[2*k + 2]) * INTERVAL '1 microsecond', z.pg_name);
        lo := CASE WHEN w1 > s_us THEN w1 ELSE s_us END;
        hi := CASE WHEN w2 < e_us THEN w2 ELSE e_us END;
        IF hi > lo THEN total := total + (hi - lo); END IF;
      END LOOP;
    END IF;
    d := d + 1;
  END LOOP;
  RETURN total::float8 / 60000000::float8;
END $f$;
CREATE FUNCTION lanque_portable.lanque_portable_sla_add_core(
    start_ts timestamptz, add_minutes float8, work_start time, work_end time, lunch_start time, lunch_end time,
    holidays date[], makeup_days date[], tz_name text) RETURNS timestamptz LANGUAGE plpgsql STABLE PARALLEL SAFE AS $f$
DECLARE
  s_us bigint; ws bigint; we bigint; ls bigint; le bigint;
  h int[]; m int[]; z record; segs bigint[]; nseg int; k int; a bigint; b bigint;
  rem numeric; s_loc bigint; cur_day bigint; s_tod bigint; first boolean := true; eff_a bigint; avail numeric;
  d date; di int; base bigint; w1 bigint; w2 bigint; eff bigint; guard int := 0;
BEGIN
  IF start_ts IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_add_minutes', 'start_ts'); END IF;
  IF add_minutes IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_add_minutes', 'add_minutes'); END IF;
  IF work_start IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_add_minutes', 'work_start'); END IF;
  IF work_end IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_add_minutes', 'work_end'); END IF;
  IF lunch_start IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_add_minutes', 'lunch_start'); END IF;
  IF lunch_end IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_add_minutes', 'lunch_end'); END IF;
  IF tz_name IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_add_minutes', 'tz_name'); END IF;
  PERFORM lanque_portable.lanque_portable_reject_inf_ts(start_ts, 'lanque_sla_add_minutes', 'start_ts');
  PERFORM lanque_portable.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_sla_add_minutes');
  IF add_minutes = 'NaN'::float8 OR add_minutes = 'Infinity'::float8 OR add_minutes = '-Infinity'::float8 OR add_minutes < 0.0 THEN
    RAISE EXCEPTION 'lanque: add_minutes must be finite and >= 0';
  END IF;
  ws := lanque_portable.lanque_portable_t_us(work_start); we := lanque_portable.lanque_portable_t_us(work_end);
  ls := lanque_portable.lanque_portable_t_us(lunch_start); le := lanque_portable.lanque_portable_t_us(lunch_end);
  IF ws >= we THEN RAISE EXCEPTION 'lanque: work_start must be before work_end'; END IF;
  rem := round(add_minutes::numeric * 60000000);
  s_us := lanque_portable.lanque_portable_ts_us(start_ts);
  IF rem = 0 THEN RETURN start_ts; END IF;
  h := lanque_portable.lanque_portable_darr(holidays); m := lanque_portable.lanque_portable_darr(makeup_days);
  SELECT * INTO z FROM lanque_portable.lanque_portable_tz(tz_name);
  segs := lanque_portable.lanque_portable_segments(ws, we, ls, le);
  nseg := coalesce(array_length(segs, 1), 0) / 2;

  IF z.fixed_off_us IS NOT NULL THEN
    s_loc := s_us + z.fixed_off_us;
    cur_day := lanque_portable.lanque_portable_day_floor(s_loc);
    s_tod := s_loc - cur_day * 86400000000;
    LOOP
      IF lanque_portable.lanque_portable_is_bd(cur_day::int, h, m) THEN
        FOR k IN 0..nseg - 1 LOOP
          a := segs[2*k + 1]; b := segs[2*k + 2];
          eff_a := CASE WHEN first THEN CASE WHEN a > s_tod THEN a ELSE s_tod END ELSE a END;
          IF b > eff_a THEN
            avail := b - eff_a;
            IF rem <= avail THEN
              RETURN lanque_portable.lanque_portable_us_ts(cur_day * 86400000000 + eff_a + rem::bigint - z.fixed_off_us);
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
    di := lanque_portable.lanque_portable_d2i(d);
    IF lanque_portable.lanque_portable_is_bd(di, h, m) THEN
      base := di::bigint * 86400000000;
      FOR k IN 0..nseg - 1 LOOP
        w1 := lanque_portable.lanque_portable_local_us(TIMESTAMP '2000-01-01' + (base + segs[2*k + 1]) * INTERVAL '1 microsecond', z.pg_name);
        w2 := lanque_portable.lanque_portable_local_us(TIMESTAMP '2000-01-01' + (base + segs[2*k + 2]) * INTERVAL '1 microsecond', z.pg_name);
        eff := CASE WHEN w1 > s_us THEN w1 ELSE s_us END;
        IF w2 > eff THEN
          avail := w2 - eff;
          IF rem <= avail THEN
            RETURN lanque_portable.lanque_portable_us_ts(eff + rem::bigint);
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
CREATE FUNCTION lanque_portable.lanque_portable_is_working_core(
    ts timestamptz, work_start time, work_end time, lunch_start time, lunch_end time,
    holidays date[], makeup_days date[], tz_name text) RETURNS boolean LANGUAGE plpgsql STABLE PARALLEL SAFE AS $f$
DECLARE
  p_us bigint; ws bigint; we bigint; ls bigint; le bigint;
  h int[]; m int[]; z record; segs bigint[]; nseg int; k int;
  loc bigint; d bigint; tod bigint; dd date; di int; base bigint; w1 bigint; w2 bigint;
BEGIN
  IF ts IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_is_working_time', 'ts'); END IF;
  IF work_start IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_is_working_time', 'work_start'); END IF;
  IF work_end IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_is_working_time', 'work_end'); END IF;
  IF lunch_start IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_is_working_time', 'lunch_start'); END IF;
  IF lunch_end IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_is_working_time', 'lunch_end'); END IF;
  IF tz_name IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_is_working_time', 'tz_name'); END IF;
  PERFORM lanque_portable.lanque_portable_reject_inf_ts(ts, 'lanque_is_working_time', 'ts');
  PERFORM lanque_portable.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_is_working_time');
  ws := lanque_portable.lanque_portable_t_us(work_start); we := lanque_portable.lanque_portable_t_us(work_end);
  ls := lanque_portable.lanque_portable_t_us(lunch_start); le := lanque_portable.lanque_portable_t_us(lunch_end);
  IF ws >= we THEN RETURN false; END IF;
  segs := lanque_portable.lanque_portable_segments(ws, we, ls, le);
  nseg := coalesce(array_length(segs, 1), 0) / 2;
  h := lanque_portable.lanque_portable_darr(holidays); m := lanque_portable.lanque_portable_darr(makeup_days);
  SELECT * INTO z FROM lanque_portable.lanque_portable_tz(tz_name);
  p_us := lanque_portable.lanque_portable_ts_us(ts);
  IF z.fixed_off_us IS NOT NULL THEN
    loc := p_us + z.fixed_off_us;
    d := lanque_portable.lanque_portable_day_floor(loc);
    IF NOT lanque_portable.lanque_portable_is_bd(d::int, h, m) THEN RETURN false; END IF;
    tod := loc - d * 86400000000;
    FOR k IN 0..nseg - 1 LOOP
      IF tod >= segs[2*k + 1] AND tod < segs[2*k + 2] THEN RETURN true; END IF;
    END LOOP;
    RETURN false;
  END IF;
  dd := (ts AT TIME ZONE z.pg_name)::date;
  di := lanque_portable.lanque_portable_d2i(dd);
  IF NOT lanque_portable.lanque_portable_is_bd(di, h, m) THEN RETURN false; END IF;
  base := di::bigint * 86400000000;
  FOR k IN 0..nseg - 1 LOOP
    w1 := lanque_portable.lanque_portable_local_us(TIMESTAMP '2000-01-01' + (base + segs[2*k + 1]) * INTERVAL '1 microsecond', z.pg_name);
    w2 := lanque_portable.lanque_portable_local_us(TIMESTAMP '2000-01-01' + (base + segs[2*k + 2]) * INTERVAL '1 microsecond', z.pg_name);
    IF p_us >= w1 AND p_us < w2 THEN RETURN true; END IF;
  END LOOP;
  RETURN false;
END $f$;
CREATE FUNCTION lanque_portable.lanque_portable_span(r tstzrange, OUT lo bigint, OUT hi bigint, OUT ok boolean) LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
DECLARE x timestamptz;
BEGIN
  ok := false;
  IF r IS NULL OR isempty(r) THEN RETURN; END IF;
  IF lower_inf(r) THEN lo := (-9223372036854775807 - 1);
  ELSE
    lo := lanque_portable.lanque_portable_ts_us(lower(r));
    IF NOT lower_inc(r) THEN lo := CASE WHEN lo = 9223372036854775807 THEN lo ELSE lo + 1 END; END IF;
  END IF;
  IF upper_inf(r) THEN hi := 9223372036854775807;
  ELSE
    hi := lanque_portable.lanque_portable_ts_us(upper(r));
    IF upper_inc(r) THEN hi := CASE WHEN hi = 9223372036854775807 THEN hi ELSE hi + 1 END; END IF;
  END IF;
  IF lo >= hi THEN RETURN; END IF;
  ok := true;
END $f$;
CREATE FUNCTION lanque_portable.lanque_portable_span_range(lo bigint, hi bigint) RETURNS tstzrange LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT AS $f$
  SELECT tstzrange(
    CASE WHEN lo = (-9223372036854775807 - 1) THEN NULL ELSE lanque_portable.lanque_portable_us_ts(lo) END,
    CASE WHEN hi = 9223372036854775807 THEN NULL ELSE lanque_portable.lanque_portable_us_ts(hi) END, '[)')
$f$;
CREATE FUNCTION lanque_portable.lanque_portable_spans(a tstzrange[], OUT lo bigint, OUT hi bigint) RETURNS SETOF record LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $f$
  SELECT s.lo, s.hi FROM unnest(a) r, LATERAL lanque_portable.lanque_portable_span(r) s WHERE s.ok
$f$;
CREATE FUNCTION lanque_portable.lanque_portable_merge(a tstzrange[]) RETURNS tstzrange[] LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
DECLARE r record; out tstzrange[] := '{}'; clo bigint; chi bigint; started boolean := false;
BEGIN
  FOR r IN SELECT lo, hi FROM lanque_portable.lanque_portable_spans(a) ORDER BY lo, hi LOOP
    IF NOT started THEN clo := r.lo; chi := r.hi; started := true;
    ELSIF r.lo <= chi THEN IF r.hi > chi THEN chi := r.hi; END IF;
    ELSE out := out || lanque_portable.lanque_portable_span_range(clo, chi); clo := r.lo; chi := r.hi;
    END IF;
  END LOOP;
  IF started THEN out := out || lanque_portable.lanque_portable_span_range(clo, chi); END IF;
  RETURN out;
END $f$;
CREATE FUNCTION lanque_portable.lanque_portable_merged_spans(a tstzrange[], OUT lo bigint, OUT hi bigint) RETURNS SETOF record LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
DECLARE r record; started boolean := false; clo bigint; chi bigint;
BEGIN
  FOR r IN SELECT s.lo, s.hi FROM lanque_portable.lanque_portable_spans(a) s ORDER BY s.lo, s.hi LOOP
    IF NOT started THEN clo := r.lo; chi := r.hi; started := true;
    ELSIF r.lo <= chi THEN IF r.hi > chi THEN chi := r.hi; END IF;
    ELSE lo := clo; hi := chi; RETURN NEXT; clo := r.lo; chi := r.hi;
    END IF;
  END LOOP;
  IF started THEN lo := clo; hi := chi; RETURN NEXT; END IF;
END $f$;
CREATE FUNCTION lanque_portable.lanque_portable_subtract(base tstzrange, cuts tstzrange[]) RETURNS tstzrange[] LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
DECLARE b record; c record; out tstzrange[] := '{}'; cursor_ bigint;
BEGIN
  SELECT * INTO b FROM lanque_portable.lanque_portable_span(base);
  IF NOT b.ok THEN RETURN '{}'::tstzrange[]; END IF;
  cursor_ := b.lo;
  FOR c IN SELECT lo, hi FROM lanque_portable.lanque_portable_merged_spans(cuts) ORDER BY lo LOOP
    IF c.hi <= cursor_ THEN CONTINUE; END IF;
    IF c.lo >= b.hi THEN EXIT; END IF;
    IF c.lo > cursor_ THEN out := out || lanque_portable.lanque_portable_span_range(cursor_, c.lo); END IF;
    cursor_ := CASE WHEN c.hi < b.hi THEN c.hi ELSE b.hi END;
    IF cursor_ >= b.hi THEN EXIT; END IF;
  END LOOP;
  IF cursor_ < b.hi THEN out := out || lanque_portable.lanque_portable_span_range(cursor_, b.hi); END IF;
  RETURN out;
END $f$;
CREATE FUNCTION lanque_portable.lanque_portable_total_seconds(a tstzrange[]) RETURNS float8 LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $f$
  SELECT (coalesce(sum(hi::numeric - lo::numeric), 0) / 1000000)::float8 FROM lanque_portable.lanque_portable_merged_spans(a)
$f$;
CREATE FUNCTION lanque_portable.lanque_portable_overlap_seconds(a tstzrange[], b tstzrange[]) RETURNS float8 LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
DECLARE alo bigint[]; ahi bigint[]; blo bigint[]; bhi bigint[]; i int := 1; j int := 1; total numeric := 0; lo bigint; hi bigint; na int; nb int;
BEGIN
  SELECT array_agg(x.lo ORDER BY x.lo), array_agg(x.hi ORDER BY x.lo) INTO alo, ahi FROM lanque_portable.lanque_portable_merged_spans(a) x;
  SELECT array_agg(x.lo ORDER BY x.lo), array_agg(x.hi ORDER BY x.lo) INTO blo, bhi FROM lanque_portable.lanque_portable_merged_spans(b) x;
  na := coalesce(array_length(alo, 1), 0); nb := coalesce(array_length(blo, 1), 0);
  WHILE i <= na AND j <= nb LOOP
    lo := greatest(alo[i], blo[j]); hi := least(ahi[i], bhi[j]);
    IF hi > lo THEN total := total + (hi::numeric - lo::numeric); END IF;
    IF ahi[i] < bhi[j] THEN i := i + 1; ELSE j := j + 1; END IF;
  END LOOP;
  RETURN (total / 1000000)::float8;
END $f$;
CREATE FUNCTION lanque_portable.lanque_is_business_day(d date, holidays date[] DEFAULT ARRAY[]::date[], makeup_days date[] DEFAULT ARRAY[]::date[]) RETURNS boolean LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
BEGIN
  IF d IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_is_business_day', 'd'); END IF;
  PERFORM lanque_portable.lanque_portable_reject_inf_date(d, 'lanque_is_business_day', 'd');
  PERFORM lanque_portable.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_is_business_day');
  RETURN lanque_portable.lanque_portable_is_bd(lanque_portable.lanque_portable_d2i(d), lanque_portable.lanque_portable_darr(holidays), lanque_portable.lanque_portable_darr(makeup_days));
END $f$;
CREATE FUNCTION lanque_portable.lanque_add_business_days(d date, n integer, holidays date[] DEFAULT ARRAY[]::date[], makeup_days date[] DEFAULT ARRAY[]::date[]) RETURNS date LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
DECLARE h int[]; m int[]; step int; rem bigint; cur bigint; di int;
BEGIN
  IF d IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_add_business_days', 'd'); END IF;
  IF n IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_add_business_days', 'n'); END IF;
  PERFORM lanque_portable.lanque_portable_reject_inf_date(d, 'lanque_add_business_days', 'd');
  PERFORM lanque_portable.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_add_business_days');
  IF n = 0 OR n = (-2147483647 - 1) THEN RETURN d; END IF;  -- Rust: i32::abs(i32::MIN) wraps, loop never runs
  h := lanque_portable.lanque_portable_darr(holidays); m := lanque_portable.lanque_portable_darr(makeup_days);
  di := lanque_portable.lanque_portable_d2i(d);
  step := CASE WHEN n > 0 THEN 1 ELSE -1 END;
  rem := abs(n::bigint);
  cur := di;
  WHILE rem > 0 LOOP
    cur := cur + step;
    IF cur > 2147483647 THEN cur := cur - 4294967296; END IF;   -- Rust i32 wrap
    IF cur < (-2147483647 - 1) THEN cur := cur + 4294967296; END IF;
    IF lanque_portable.lanque_portable_is_bd(cur::int, h, m) THEN rem := rem - 1; END IF;
  END LOOP;
  RETURN lanque_portable.lanque_portable_i2d(cur::int);
END $f$;
CREATE FUNCTION lanque_portable.lanque_business_days_between(start_d date, end_d date, holidays date[] DEFAULT ARRAY[]::date[], makeup_days date[] DEFAULT ARRAY[]::date[]) RETURNS integer LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
BEGIN
  IF start_d IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_business_days_between', 'start_d'); END IF;
  IF end_d IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_business_days_between', 'end_d'); END IF;
  PERFORM lanque_portable.lanque_portable_reject_inf_date(start_d, 'lanque_business_days_between', 'start_d');
  PERFORM lanque_portable.lanque_portable_reject_inf_date(end_d, 'lanque_business_days_between', 'end_d');
  PERFORM lanque_portable.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_business_days_between');
  RETURN lanque_portable.lanque_portable_bd_between(lanque_portable.lanque_portable_d2i(start_d), lanque_portable.lanque_portable_d2i(end_d), lanque_portable.lanque_portable_darr(holidays), lanque_portable.lanque_portable_darr(makeup_days));
END $f$;
CREATE FUNCTION lanque_portable.lanque_next_business_day(d date, holidays date[] DEFAULT ARRAY[]::date[], makeup_days date[] DEFAULT ARRAY[]::date[]) RETURNS date LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
DECLARE h int[]; m int[]; cur bigint;
BEGIN
  IF d IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_next_business_day', 'd'); END IF;
  PERFORM lanque_portable.lanque_portable_reject_inf_date(d, 'lanque_next_business_day', 'd');
  PERFORM lanque_portable.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_next_business_day');
  h := lanque_portable.lanque_portable_darr(holidays); m := lanque_portable.lanque_portable_darr(makeup_days);
  cur := lanque_portable.lanque_portable_d2i(d);
  WHILE NOT lanque_portable.lanque_portable_is_bd(cur::int, h, m) LOOP
    cur := cur + 1;
    IF cur > 2147483647 THEN cur := cur - 4294967296; END IF;
  END LOOP;
  RETURN lanque_portable.lanque_portable_i2d(cur::int);
END $f$;
CREATE FUNCTION lanque_portable.lanque_month_end_business_day(year integer, month integer, holidays date[] DEFAULT ARRAY[]::date[], makeup_days date[] DEFAULT ARRAY[]::date[]) RETURNS date LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
DECLARE h int[]; m int[]; mu bigint; ny int; nm int; first_next date; cur bigint;
BEGIN
  IF year IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_month_end_business_day', 'year'); END IF;
  IF month IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_month_end_business_day', 'month'); END IF;
  PERFORM lanque_portable.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_month_end_business_day');
  mu := CASE WHEN month < 0 THEN month::bigint + 4294967296 ELSE month::bigint END;  -- Rust: month as u32
  IF NOT (mu BETWEEN 1 AND 12) THEN RAISE EXCEPTION 'lanque: invalid month %', mu; END IF;
  IF mu = 12 THEN ny := year + 1; nm := 1; ELSE ny := year; nm := mu::int + 1; END IF;
  -- chrono NaiveDate::from_ymd_opt: astronomical year, valid for |year| <= 262143
  IF ny < -262143 OR ny > 262143 THEN RAISE EXCEPTION 'lanque: invalid year/month %/%', year, mu; END IF;
  first_next := make_date(CASE WHEN ny <= 0 THEN ny - 1 ELSE ny END, nm, 1);  -- PG has no year 0
  IF NOT isfinite(first_next) THEN RAISE EXCEPTION 'lanque: invalid year/month %/%', year, mu; END IF;
  h := lanque_portable.lanque_portable_darr(holidays); m := lanque_portable.lanque_portable_darr(makeup_days);
  cur := lanque_portable.lanque_portable_d2i(first_next) - 1;
  WHILE NOT lanque_portable.lanque_portable_is_bd(cur::int, h, m) LOOP cur := cur - 1; END LOOP;
  RETURN lanque_portable.lanque_portable_i2d(cur::int);
END $f$;
CREATE FUNCTION lanque_portable.lanque_business_days_series(start_d date, end_d date, holidays date[] DEFAULT ARRAY[]::date[], makeup_days date[] DEFAULT ARRAY[]::date[]) RETURNS SETOF date LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
DECLARE h int[]; m int[]; s bigint; e bigint; cur bigint;
BEGIN
  IF start_d IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_business_days_series', 'start_d'); END IF;
  IF end_d IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_business_days_series', 'end_d'); END IF;
  PERFORM lanque_portable.lanque_portable_reject_inf_date(start_d, 'lanque_business_days_series', 'start_d');
  PERFORM lanque_portable.lanque_portable_reject_inf_date(end_d, 'lanque_business_days_series', 'end_d');
  PERFORM lanque_portable.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_business_days_series');
  h := lanque_portable.lanque_portable_darr(holidays); m := lanque_portable.lanque_portable_darr(makeup_days);
  s := lanque_portable.lanque_portable_d2i(start_d); e := lanque_portable.lanque_portable_d2i(end_d);
  cur := s;
  WHILE cur <= e LOOP
    IF lanque_portable.lanque_portable_is_bd(cur::int, h, m) THEN RETURN NEXT lanque_portable.lanque_portable_i2d(cur::int); END IF;
    cur := cur + 1;
  END LOOP;
  RETURN;
END $f$;
CREATE FUNCTION lanque_portable.lanque_tw_holidays(year integer) RETURNS date[] LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT AS $f$
  SELECT lanque_portable.lanque_portable_tw_holidays_unchecked(year)
$f$;
CREATE FUNCTION lanque_portable.lanque_tw_makeup_days(year integer) RETURNS date[] LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT AS $f$
  SELECT lanque_portable.lanque_portable_tw_makeups_unchecked(year)
$f$;
CREATE FUNCTION lanque_portable.lanque_sla_minutes(start_ts timestamp with time zone, end_ts timestamp with time zone, work_start time without time zone DEFAULT '09:00:00'::time without time zone, work_end time without time zone DEFAULT '18:00:00'::time without time zone, lunch_start time without time zone DEFAULT '12:00:00'::time without time zone, lunch_end time without time zone DEFAULT '13:00:00'::time without time zone, holidays date[] DEFAULT ARRAY[]::date[], makeup_days date[] DEFAULT ARRAY[]::date[], tz_name text DEFAULT 'Asia/Taipei'::text) RETURNS double precision
 LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $f$
  SELECT lanque_portable.lanque_portable_sla_minutes_core(start_ts, end_ts, work_start, work_end, lunch_start, lunch_end, holidays, makeup_days, tz_name)
$f$;
CREATE FUNCTION lanque_portable.lanque_sla_add_minutes(start_ts timestamp with time zone, add_minutes double precision, work_start time without time zone DEFAULT '09:00:00'::time without time zone, work_end time without time zone DEFAULT '18:00:00'::time without time zone, lunch_start time without time zone DEFAULT '12:00:00'::time without time zone, lunch_end time without time zone DEFAULT '13:00:00'::time without time zone, holidays date[] DEFAULT ARRAY[]::date[], makeup_days date[] DEFAULT ARRAY[]::date[], tz_name text DEFAULT 'Asia/Taipei'::text) RETURNS timestamp with time zone
 LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $f$
  SELECT lanque_portable.lanque_portable_sla_add_core(start_ts, add_minutes, work_start, work_end, lunch_start, lunch_end, holidays, makeup_days, tz_name)
$f$;
CREATE FUNCTION lanque_portable.lanque_is_working_time(ts timestamp with time zone, work_start time without time zone DEFAULT '09:00:00'::time without time zone, work_end time without time zone DEFAULT '18:00:00'::time without time zone, lunch_start time without time zone DEFAULT '12:00:00'::time without time zone, lunch_end time without time zone DEFAULT '13:00:00'::time without time zone, holidays date[] DEFAULT ARRAY[]::date[], makeup_days date[] DEFAULT ARRAY[]::date[], tz_name text DEFAULT 'Asia/Taipei'::text) RETURNS boolean
 LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $f$
  SELECT lanque_portable.lanque_portable_is_working_core(ts, work_start, work_end, lunch_start, lunch_end, holidays, makeup_days, tz_name)
$f$;
CREATE FUNCTION lanque_portable.lanque_sla_breach_minutes(start_ts timestamp with time zone, end_ts timestamp with time zone, target_minutes double precision, work_start time without time zone DEFAULT '09:00:00'::time without time zone, work_end time without time zone DEFAULT '18:00:00'::time without time zone, lunch_start time without time zone DEFAULT '12:00:00'::time without time zone, lunch_end time without time zone DEFAULT '13:00:00'::time without time zone, holidays date[] DEFAULT ARRAY[]::date[], makeup_days date[] DEFAULT ARRAY[]::date[], tz_name text DEFAULT 'Asia/Taipei'::text) RETURNS double precision
 LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE AS $f$
DECLARE used float8; diff float8;
BEGIN
  IF start_ts IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_breach_minutes', 'start_ts'); END IF;
  IF end_ts IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_breach_minutes', 'end_ts'); END IF;
  IF target_minutes IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_breach_minutes', 'target_minutes'); END IF;
  IF work_start IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_breach_minutes', 'work_start'); END IF;
  IF work_end IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_breach_minutes', 'work_end'); END IF;
  IF lunch_start IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_breach_minutes', 'lunch_start'); END IF;
  IF lunch_end IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_breach_minutes', 'lunch_end'); END IF;
  IF tz_name IS NULL THEN PERFORM lanque_portable.lanque_portable_null_arg('lanque_sla_breach_minutes', 'tz_name'); END IF;
  PERFORM lanque_portable.lanque_portable_reject_inf_cal(holidays, makeup_days, 'lanque_sla_breach_minutes');
  used := lanque_portable.lanque_portable_sla_minutes_core(start_ts, end_ts, work_start, work_end, lunch_start, lunch_end, holidays, makeup_days, tz_name);
  diff := used - target_minutes;
  -- Rust f64::max: NaN is ignored
  IF diff = 'NaN'::float8 THEN RETURN 0.0; END IF;
  IF diff > 0.0 THEN RETURN diff; END IF;
  RETURN 0.0;
END $f$;
CREATE FUNCTION lanque_portable.lanque_range_merge(ranges_in tstzrange[]) RETURNS tstzrange[] LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT AS $f$
  SELECT lanque_portable.lanque_portable_merge(ranges_in)
$f$;
CREATE FUNCTION lanque_portable.lanque_range_subtract(base tstzrange, cuts tstzrange[]) RETURNS tstzrange[] LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT AS $f$
  SELECT lanque_portable.lanque_portable_subtract(base, cuts)
$f$;
CREATE FUNCTION lanque_portable.lanque_range_gaps(ranges_in tstzrange[], bounds tstzrange) RETURNS tstzrange[] LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT AS $f$
  SELECT lanque_portable.lanque_portable_subtract(bounds, ranges_in)
$f$;
CREATE FUNCTION lanque_portable.lanque_range_total_seconds(ranges_in tstzrange[]) RETURNS double precision LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT AS $f$
  SELECT lanque_portable.lanque_portable_total_seconds(ranges_in)
$f$;
CREATE FUNCTION lanque_portable.lanque_range_overlap_seconds(a tstzrange[], b tstzrange[]) RETURNS double precision LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT AS $f$
  SELECT lanque_portable.lanque_portable_overlap_seconds(a, b)
$f$;

COMMIT;
