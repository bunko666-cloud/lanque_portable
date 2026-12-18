#!/usr/bin/env python3
"""Three-way oracle for lanque: Python reference vs Rust lanque vs lanque_portable.
Functional comparison only (no timing).
Usage: oracle_lanque.py --psql PATH --host SOCKDIR --port PORT --db DB --rust-schema public --port-schema lanque_portable --outdir DIR --tag NAME
The database must contain Rust lanque in --rust-schema and lanque_portable in --port-schema.
"""
import argparse, subprocess, json, math, os, random, datetime as dt
from zoneinfo import ZoneInfo
from decimal import Decimal, ROUND_HALF_UP

ap = argparse.ArgumentParser()
ap.add_argument("--psql", required=True); ap.add_argument("--host", required=True)
ap.add_argument("--port", required=True); ap.add_argument("--db", required=True)
ap.add_argument("--rust-schema", default="public")
ap.add_argument("--port-schema", default="lanque_portable")
ap.add_argument("--outdir", required=True); ap.add_argument("--tag", required=True)
A = ap.parse_args()

def psql(sql):
    p = subprocess.run([A.psql, "-X", "-q", "-A", "-t", "-F", "\t", "-h", A.host, "-p", A.port, "-d", A.db, "-v", "ON_ERROR_STOP=0"],
                       input=sql, capture_output=True, text=True)
    return p.stdout, p.stderr

# ---------------- Python reference implementation (mirrors Rust lanque 0.1.0) ----------------
class Err(Exception):
    pass
D0 = dt.date(2000, 1, 1)
EPOCH_UTC = dt.datetime(2000, 1, 1, tzinfo=dt.timezone.utc)
DAY = 86400000000
I32MIN = -2147483648; I32MAX = 2147483647

def d2i(d):
    if d == "inf": return I32MAX
    if d == "-inf": return I32MIN
    return (d - D0).days
def i32wrap(x):
    x %= 2**32
    return x - 2**32 if x >= 2**31 else x

HOL = {
2024: [(1,1),(2,8),(2,9),(2,10),(2,11),(2,12),(2,13),(2,14),(2,28),(4,4),(4,5),(6,10),(9,17),(10,10)],
2025: [(1,1),(1,25),(1,26),(1,27),(1,28),(1,29),(1,30),(1,31),(2,1),(2,2),(2,28),(4,3),(4,4),(5,30),(5,31),(10,6),(10,10)],
2026: [(1,1),(2,16),(2,17),(2,18),(2,19),(2,20),(2,27),(2,28),(4,3),(4,4),(4,5),(4,6),(5,1),(6,19),(9,25),(9,28),(10,9),(10,10),(10,26),(12,25)],
2027: [(1,1),(2,5),(2,6),(2,7),(2,8),(2,9),(2,28),(3,1),(4,4),(4,5),(5,1),(6,9),(9,15),(9,28),(10,10),(10,11),(10,25),(12,25)],
}
MK = {2024: [(2,17)], 2025: [(2,8)]}

def wd(d): return (d + 5) % 7
def is_bd(d, h, m):
    if d in h: return False
    if d in m: return True
    return wd(d) < 5
def darr(a):
    if a is None: return []
    return [d2i(x) for x in a if x is not None]

def bd_between(s, e, h, m):
    if s > e: return -bd_between(e, s, h, m)
    total = e - s + 1
    fw = total // 7; rem = total % 7
    cnt = fw * 5
    swd = wd(s)
    for i in range(rem):
        if (swd + i) % 7 < 5: cnt += 1
    for idx, x in enumerate(h):
        if s <= x <= e and wd(x) < 5 and x not in h[:idx]: cnt -= 1
    for idx, x in enumerate(m):
        if s <= x <= e and wd(x) >= 5 and x not in h and x not in m[:idx]: cnt += 1
    return i32wrap(cnt)

def need(*vals):
    for i, v in vals:
        if v is None: raise Err("argument %d must not be null" % i)

# chrono-tz 0.10.4 names -> IANA names Python zoneinfo understands, fixed offsets of Rust fast path
TZMAP = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "chrono_to_pg_tz_map.json")))
FIXED = {"Asia/Taipei":8*3600,"Asia/Shanghai":8*3600,"Asia/Singapore":8*3600,"Asia/Hong_Kong":8*3600,"Asia/Manila":8*3600,
 "UTC":0,"Etc/UTC":0,"GMT":0,"Asia/Tokyo":9*3600,"Asia/Seoul":9*3600,"Asia/Bangkok":7*3600,"Asia/Ho_Chi_Minh":7*3600,"Asia/Jakarta":7*3600,
 "Asia/Kolkata":5*3600+1800}

def tzinfo_of(name):
    if name is None: raise Err("argument null tz")
    if name not in TZMAP: raise Err("lanque: unknown timezone '%s'" % name)
    return TZMAP[name]

def t_us(t):
    # t: datetime.time or '24:00'
    if t == "24:00": return 0
    return ((t.hour * 60 + t.minute) * 60 + t.second) * 1000000 + t.microsecond

def ts_us(x):
    # aware datetime or 'inf'/'-inf'
    if x == "inf": return 2**63 - 1
    if x == "-inf": return -2**63
    d = x.astimezone(dt.timezone.utc) - EPOCH_UTC
    return (d.days * 86400 + d.seconds) * 1000000 + d.microseconds

def us_to_utc(us):
    return EPOCH_UTC + dt.timedelta(microseconds=us)

def floor_div(a, b):
    return a // b

def segments(ws, we, ls, le):
    if ws >= we: return []
    if ls < le and ls > ws and le < we: return [(ws, ls), (le, we)]
    return [(ws, we)]

def local_naive_to_us(naive, tzname):
    """chrono from_local_datetime: earliest(); gap -> treat naive as UTC"""
    zi = ZoneInfo(tzname)
    cands = []
    for fold in (0, 1):
        aware = naive.replace(tzinfo=zi, fold=fold)
        back = aware.astimezone(dt.timezone.utc).astimezone(zi).replace(tzinfo=None)
        if back == naive:
            cands.append(aware.astimezone(dt.timezone.utc))
    if cands:
        return ts_us(min(cands))
    return ts_us(naive.replace(tzinfo=dt.timezone.utc))

def local_date_of(us, tzname):
    return us_to_utc(us).astimezone(ZoneInfo(tzname))

def sla_minutes(s, e, ws, we, ls, le, hol, mk, tz):
    s_us = ts_us(s); e_us = ts_us(e)
    ws = t_us(ws); we = t_us(we); ls = t_us(ls); le = t_us(le)
    if e_us <= s_us or ws >= we: return 0.0
    h = darr(hol); m = darr(mk)
    name = tzinfo_of(tz)
    segs = segments(ws, we, ls, le)
    total = 0
    if tz in FIXED:
        off = FIXED[tz] * 1000000
        s_loc = s_us + off; e_loc = e_us + off
        s_day = floor_div(s_loc, DAY); e_day = floor_div(e_loc, DAY)
        if s_day == e_day:
            if is_bd(s_day, h, m):
                s_tod = s_loc % DAY; e_tod = e_loc % DAY
                for a, b in segs:
                    lo = max(a, s_tod); hi = min(b, e_tod)
                    if hi > lo: total += hi - lo
            return total / 60000000
        if is_bd(s_day, h, m):
            s_tod = s_loc % DAY
            for a, b in segs:
                lo = max(a, s_tod)
                if b > lo: total += b - lo
        if e_day > s_day + 1:
            total += bd_between(s_day + 1, e_day - 1, h, m) * sum(b - a for a, b in segs)
        if is_bd(e_day, h, m):
            e_tod = e_loc % DAY
            for a, b in segs:
                hi = min(b, e_tod)
                if hi > a: total += hi - a
        return total / 60000000
    cur = local_date_of(s_us, name).date(); last = local_date_of(e_us, name).date()
    while cur <= last:
        if is_bd(d2i(cur), h, m):
            for a, b in segs:
                w1 = local_naive_to_us(dt.datetime.combine(cur, dt.time()) + dt.timedelta(microseconds=a), name)
                w2 = local_naive_to_us(dt.datetime.combine(cur, dt.time()) + dt.timedelta(microseconds=b), name)
                lo = max(w1, s_us); hi = min(w2, e_us)
                if hi > lo: total += hi - lo
        cur += dt.timedelta(days=1)
    return total / 60000000

def sla_add(s, add, ws, we, ls, le, hol, mk, tz):
    if not math.isfinite(add) or add < 0: raise Err("lanque: add_minutes must be finite and >= 0")
    ws_ = t_us(ws); we_ = t_us(we); ls_ = t_us(ls); le_ = t_us(le)
    if ws_ >= we_: raise Err("lanque: work_start must be before work_end")
    rem = int(Decimal(repr(add) if 'e' not in repr(add) else str(add)).__mul__(60000000).quantize(Decimal(1), rounding=ROUND_HALF_UP)) if False else None
    # Rust: (add_minutes * 60_000_000.0).round() : half away from zero
    prod = add * 60000000.0
    rem = int(math.floor(prod + 0.5))
    s_us = ts_us(s)
    if rem == 0: return s
    h = darr(hol); m = darr(mk)
    name = tzinfo_of(tz)
    segs = segments(ws_, we_, ls_, le_)
    if tz in FIXED:
        off = FIXED[tz] * 1000000
        s_loc = s_us + off
        cur_day = floor_div(s_loc, DAY); s_tod = s_loc % DAY; first = True
        while True:
            if is_bd(cur_day, h, m):
                for a, b in segs:
                    eff_a = max(a, s_tod) if first else a
                    if b > eff_a:
                        avail = b - eff_a
                        if rem <= avail:
                            return cur_day * DAY + eff_a + rem - off
                        rem -= avail
            first = False
            cur_day += 1
    cur = local_date_of(s_us, name).date()
    while True:
        if is_bd(d2i(cur), h, m):
            for a, b in segs:
                w1 = local_naive_to_us(dt.datetime.combine(cur, dt.time()) + dt.timedelta(microseconds=a), name)
                w2 = local_naive_to_us(dt.datetime.combine(cur, dt.time()) + dt.timedelta(microseconds=b), name)
                eff = max(w1, s_us)
                if w2 > eff:
                    avail = w2 - eff
                    if rem <= avail:
                        return eff + rem
                    rem -= avail
        cur += dt.timedelta(days=1)

def is_working(ts, ws, we, ls, le, hol, mk, tz):
    ws_ = t_us(ws); we_ = t_us(we)
    if ws_ >= we_: return False
    segs = segments(ws_, we_, t_us(ls), t_us(le))
    h = darr(hol); m = darr(mk)
    name = tzinfo_of(tz)
    p = ts_us(ts)
    if tz in FIXED:
        loc = p + FIXED[tz] * 1000000
        d = floor_div(loc, DAY)
        if not is_bd(d, h, m): return False
        tod = loc % DAY
        return any(a <= tod < b for a, b in segs)
    dd = local_date_of(p, name).date()
    if not is_bd(d2i(dd), h, m): return False
    for a, b in segs:
        w1 = local_naive_to_us(dt.datetime.combine(dd, dt.time()) + dt.timedelta(microseconds=a), name)
        w2 = local_naive_to_us(dt.datetime.combine(dd, dt.time()) + dt.timedelta(microseconds=b), name)
        if w1 <= p < w2: return True
    return False

def rust_max0(x):
    if math.isnan(x): return 0.0
    return x if x > 0 else 0.0

# ranges: each range is None (SQL NULL element) or dict
I64MIN = -2**63; I64MAX = 2**63 - 1
def span(r):
    if r is None or r.get("empty"): return None
    if r["lo"] is None: lo = I64MIN
    else:
        lo = r["lo"]
        if not r["li"]: lo = min(lo + 1, I64MAX)
    if r["hi"] is None: hi = I64MAX
    else:
        hi = r["hi"]
        if r["ui"]: hi = min(hi + 1, I64MAX)
    if lo >= hi: return None
    return (lo, hi)
def merge(spans):
    sp = sorted(s for s in spans if s is not None)
    out = []
    for s in sp:
        if out and s[0] <= out[-1][1]:
            if s[1] > out[-1][1]: out[-1] = (out[-1][0], s[1])
        else: out.append(s)
    return out
def subtract(base, cuts):
    if base is None: return []
    m = merge(cuts); out = []; cur = base[0]
    for c in m:
        if c[1] <= cur: continue
        if c[0] >= base[1]: break
        if c[0] > cur: out.append((cur, c[0]))
        cur = min(c[1], base[1])
        if cur >= base[1]: break
    if cur < base[1]: out.append((cur, base[1]))
    return out
def total_seconds(a):
    return sum(h - l for l, h in merge(a)) / 1000000.0
def overlap_seconds(a, b):
    ma = merge(a); mb = merge(b); i = j = 0; tot = 0
    while i < len(ma) and j < len(mb):
        lo = max(ma[i][0], mb[j][0]); hi = min(ma[i][1], mb[j][1])
        if hi > lo: tot += hi - lo
        if ma[i][1] < mb[j][1]: i += 1
        else: j += 1
    return tot / 1000000.0


# ---------------- SQL literal helpers ----------------
def q(s): return "'" + str(s).replace("'", "''") + "'"
def dlit(d):
    if d is None: return "NULL::date"
    if d == "inf": return "'infinity'::date"
    if d == "-inf": return "'-infinity'::date"
    return "DATE '%s'" % d.isoformat()
def darrlit(a):
    if a is None: return "NULL::date[]"
    if not a: return "'{}'::date[]"
    return "ARRAY[%s]::date[]" % ",".join(dlit(x) for x in a)
def tlit(t):
    if t is None: return "NULL::time"
    if t == "24:00": return "'24:00'::time"
    return "'%s'::time" % t.isoformat()
def tslit(x, tz=None):
    if x is None: return "NULL::timestamptz"
    if x == "inf": return "'infinity'::timestamptz"
    if x == "-inf": return "'-infinity'::timestamptz"
    return "'%s'::timestamptz" % x.isoformat(sep=" ")
def flit(x):
    if x is None: return "NULL::float8"
    if isinstance(x, str): return "'%s'::float8" % x
    return repr(float(x)) + "::float8"
def ilit(x): return "NULL::int" if x is None else "%d::int" % x
def us_lit_ts(us):
    # microseconds since 2000 UTC -> timestamptz literal with microseconds
    t = EPOCH_UTC + dt.timedelta(microseconds=us)
    return t
def rlit(r):
    if r is None: return "NULL::tstzrange"
    if r.get("empty"): return "'empty'::tstzrange"
    lo = "" if r["lo"] is None else '"%s"' % us_to_utc(r["lo"]).strftime("%Y-%m-%d %H:%M:%S.%f+00")
    hi = "" if r["hi"] is None else '"%s"' % us_to_utc(r["hi"]).strftime("%Y-%m-%d %H:%M:%S.%f+00")
    return "'%s%s,%s%s'::tstzrange" % ("[" if r["li"] else "(", lo, hi, "]" if r["ui"] else ")")
def rarrlit(a):
    if a is None: return "NULL::tstzrange[]"
    if not a: return "'{}'::tstzrange[]"
    return "ARRAY[%s]::tstzrange[]" % ",".join(rlit(x) for x in a)

# ---------------- cases ----------------
rng = random.Random(20261218)
CASES = []  # dict(fn, key, sql_template with {S}, ref)  ref: ('ok', python value) or ('err', msg) ; value normalized later
def addcase(fn, key, sql, ref, kind, setup=None):
    CASES.append(dict(fn=fn, key=key, sql=sql, ref=ref, kind=kind, setup=setup))

def ref_of(f):
    try:
        return ("ok", f())
    except Err as e:
        return ("err", str(e))

def D(y, m, d): return dt.date(y, m, d)
TPE = dt.timezone(dt.timedelta(hours=8))
def TS(y, mo, d, h=0, mi=0, s=0, us=0, tz=TPE): return dt.datetime(y, mo, d, h, mi, s, us, tzinfo=tz)
UTC = dt.timezone.utc

TW = {y: [D(y, m, d) for m, d in HOL[y]] for y in HOL}
TMK = {y: [D(y, m, d) for m, d in MK.get(y, [])] for y in HOL}

# --- calendar dates of interest ---
dates = [D(2026,2,13), D(2026,2,14), D(2026,2,15), D(2026,2,16), D(2026,2,17), D(2026,2,20), D(2026,2,23), D(2026,2,27),
         D(2024,2,17), D(2025,2,8), D(2025,1,27), D(2025,2,1), D(2026,1,1), D(2025,12,31), D(2026,12,25), D(2026,12,31),
         D(2027,1,1), D(2027,2,5), D(2027,2,28), D(2027,3,1), D(2024,2,28), D(2026,4,3), D(2026,4,6), D(2026,5,1),
         D(2026,9,25), D(2026,10,9), D(2026,10,26), D(2000,1,1), D(1999,12,31), D(1970,1,1)]
dates += [D(2026,1,1) + dt.timedelta(days=rng.randint(0, 364)) for _ in range(25)]
holsets = [("none", [], []), ("null", None, None),
           ("tw2026", TW[2026], TMK[2026]), ("tw2024", TW[2024], TMK[2024]), ("tw2025", TW[2025], TMK[2025]),
           ("tw2027", TW[2027], TMK[2027]), ("tw2026_nullhol", None, TMK[2026]),
           ("nullelem", [None, D(2026,2,13)], [None]),
           ("dup", [D(2026,2,13), D(2026,2,13)], [D(2026,2,14), D(2026,2,14)]),
           ("hol_on_makeup", [D(2026,2,14)], [D(2026,2,14)])]

for d in dates:
    for hn, h, m in holsets:
        ref = ref_of(lambda: (need((0, d)), is_bd(d2i(d), darr(h), darr(m)))[1])
        addcase("lanque_is_business_day", "%s|%s" % (d, hn), "SELECT {S}lanque_is_business_day(%s, %s, %s)" % (dlit(d), darrlit(h), darrlit(m)), ref, "bool")
    addcase("lanque_is_business_day", "%s|default" % d, "SELECT {S}lanque_is_business_day(%s)" % dlit(d), ("ok", is_bd(d2i(d), [], [])), "bool")
addcase("lanque_is_business_day", "null", "SELECT {S}lanque_is_business_day(NULL)", ("err", "argument 0 must not be null"), "bool")

ns = [0, 1, -1, 2, 3, 5, -5, 10, -10, 22, -22, 60, 250, -250]
for d in dates[::2] + dates[-10:]:
    for n in ns:
        for hn, h, m in holsets[:6]:
            def f(d=d, n=n, h=h, m=m):
                need((0, d), (1, n))
                if n == 0: return d2i(d)
                hh = darr(h); mm = darr(m)
                step = 1 if n > 0 else -1; rem = abs(n); cur = d2i(d)
                while rem > 0:
                    cur = i32wrap(cur + step)
                    if is_bd(cur, hh, mm): rem -= 1
                return cur
            addcase("lanque_add_business_days", "%s|%d|%s" % (d, n, hn), "SELECT {S}lanque_add_business_days(%s, %s, %s, %s)" % (dlit(d), ilit(n), darrlit(h), darrlit(m)), ref_of(f), "date_i")
addcase("lanque_add_business_days", "null_n", "SELECT {S}lanque_add_business_days('2026-02-13', NULL)", ("err", "argument 1 must not be null"), "date_i")
addcase("lanque_add_business_days", "null_d", "SELECT {S}lanque_add_business_days(NULL, 1)", ("err", "argument 0 must not be null"), "date_i")

pairs = []
for i in range(len(dates)):
    for j in range(len(dates)):
        if (i * 7 + j * 3) % 5 == 0: pairs.append((dates[i], dates[j]))
for s_, e_ in pairs:
    for hn, h, m in holsets[:7] + holsets[8:]:
        ref = ref_of(lambda s_=s_, e_=e_, h=h, m=m: (need((0, s_), (1, e_)), bd_between(d2i(s_), d2i(e_), darr(h), darr(m)))[1])
        addcase("lanque_business_days_between", "%s|%s|%s" % (s_, e_, hn), "SELECT {S}lanque_business_days_between(%s, %s, %s, %s)" % (dlit(s_), dlit(e_), darrlit(h), darrlit(m)), ref, "int")
addcase("lanque_business_days_between", "null", "SELECT {S}lanque_business_days_between(NULL, '2026-02-20')", ("err", "argument 0 must not be null"), "int")

for d in dates:
    for hn, h, m in holsets:
        def f(d=d, h=h, m=m):
            cur = d2i(d)
            while not is_bd(cur, darr(h), darr(m)): cur = i32wrap(cur + 1)
            return cur
        addcase("lanque_next_business_day", "%s|%s" % (d, hn), "SELECT {S}lanque_next_business_day(%s, %s, %s)" % (dlit(d), darrlit(h), darrlit(m)), ref_of(f), "date_i")
addcase("lanque_next_business_day", "null", "SELECT {S}lanque_next_business_day(NULL)", ("err", "argument 0 must not be null"), "date_i")

def month_end_ref(y, mo, h, m):
    need((0, y), (1, mo))
    mu = mo + 2**32 if mo < 0 else mo
    if not (1 <= mu <= 12): raise Err("lanque: invalid month %d" % mu)
    ny, nm = (y + 1, 1) if mu == 12 else (y, mu + 1)
    if ny < -262143 or ny > 262143: raise Err("lanque: invalid year/month %d/%d" % (y, mu))
    # first day of next month, proleptic Gregorian; Rata Die (0001-01-01 = 1)
    if ny >= 1:
        cur = dt.date(ny, nm, 1).toordinal() - D0.toordinal() - 1
    else:
        # days from ny-01-01 to 0001-01-01, proleptic Gregorian
        days = 0
        for yy in range(ny, 1):
            days += 366 if (yy % 4 == 0 and (yy % 100 != 0 or yy % 400 == 0)) else 365
        cur = -days + (dt.date(4, nm, 1).toordinal() - dt.date(4, 1, 1).toordinal()) + dt.date(1, 1, 1).toordinal() - D0.toordinal() - 1
    # PG dates before 4714-11-24 BC are out of range for Rust too (checked separately)
    while not is_bd(cur, darr(h), darr(m)): cur -= 1
    return cur
yms = [(y, mth) for y in (2024, 2025, 2026, 2027) for mth in range(1, 13)] + [(2026, 0), (2026, 13), (2026, -3), (0, 1), (0, 2), (-1, 12), (-1, 1), (300000, 1), (2023, 2), (2028, 2)]
for y, mth in yms:
    for hn, h, m in (holsets[0], holsets[2], holsets[3], holsets[4]):
        addcase("lanque_month_end_business_day", "%d|%d|%s" % (y, mth, hn), "SELECT {S}lanque_month_end_business_day(%s, %s, %s, %s)" % (ilit(y), ilit(mth), darrlit(h), darrlit(m)), ref_of(lambda y=y, mth=mth, h=h, m=m: month_end_ref(y, mth, h, m)), "date_i")
addcase("lanque_month_end_business_day", "null", "SELECT {S}lanque_month_end_business_day(2026, NULL)", ("err", "argument 1 must not be null"), "date_i")

series_pairs = [(D(2026,2,13), D(2026,2,23)), (D(2026,2,23), D(2026,2,13)), (D(2026,2,16), D(2026,2,16)), (D(2025,12,28), D(2026,1,3)),
                (D(2024,2,7), D(2024,2,19)), (D(2025,1,24), D(2025,2,9)), (D(2027,2,1), D(2027,3,2)), (D(2026,1,1), D(2026,12,31)),
                (D(2026,4,2), D(2026,4,7)), (D(2026,9,24), D(2026,9,29))]
for s_, e_ in series_pairs:
    for hn, h, m in holsets[:6] + [holsets[8]]:
        def f(s_=s_, e_=e_, h=h, m=m):
            out = []; cur = d2i(s_)
            while cur <= d2i(e_):
                if is_bd(cur, darr(h), darr(m)): out.append(cur)
                cur += 1
            return out
        addcase("lanque_business_days_series", "%s|%s|%s" % (s_, e_, hn), "SELECT array_agg(x ORDER BY o) FROM {S}lanque_business_days_series(%s, %s, %s, %s) WITH ORDINALITY x(x, o)" % (dlit(s_), dlit(e_), darrlit(h), darrlit(m)), ref_of(f), "date_i_arr")
addcase("lanque_business_days_series", "null", "SELECT array_agg(x) FROM {S}lanque_business_days_series(NULL, '2026-02-20') x", ("err", "argument 0 must not be null"), "date_i_arr")

for y in list(range(2020, 2033)) + [0, -1, 20240]:
    addcase("lanque_tw_holidays", str(y), "SELECT {S}lanque_tw_holidays(%s)" % ilit(y), ("ok", [d2i(D(y, m, d)) for m, d in HOL.get(y, [])]) if -4713 < y < 5874898 else ("ok", []), "date_i_arr")
    addcase("lanque_tw_makeup_days", str(y), "SELECT {S}lanque_tw_makeup_days(%s)" % ilit(y), ("ok", [d2i(D(y, m, d)) for m, d in MK.get(y, [])]), "date_i_arr")
addcase("lanque_tw_holidays", "null", "SELECT {S}lanque_tw_holidays(NULL)", ("null", None), "date_i_arr")
addcase("lanque_tw_makeup_days", "null", "SELECT {S}lanque_tw_makeup_days(NULL)", ("null", None), "date_i_arr")

# ---------------- SLA cases ----------------
T = dt.time
DEF = dict(ws=T(9), we=T(18), ls=T(12), le=T(13))
scheds = [("default", DEF),
          ("nolunch", dict(ws=T(9), we=T(18), ls=T(13), le=T(12))),
          ("lunch_outside", dict(ws=T(9), we=T(18), ls=T(8), le=T(10))),
          ("night", dict(ws=T(22), we=T(23, 59, 59), ls=T(0), le=T(0))),
          ("early", dict(ws=T(6, 30), we=T(15, 15, 30, 500000), ls=T(11), le=T(11, 45))),
          ("ws>=we", dict(ws=T(18), we=T(9), ls=T(12), le=T(13))),
          ("we24", dict(ws=T(0), we="24:00", ls=T(0), le=T(0))),
          ("ws24", dict(ws="24:00", we=T(23), ls=T(0), le=T(0))),
          ("fullday", dict(ws=T(0), we=T(23, 59, 59, 999999), ls=T(0), le=T(0)))]
hols_sla = [("none", [], []), ("null", None, None), ("tw2026", TW[2026], TMK[2026]), ("tw2024", TW[2024], TMK[2024]),
            ("tw2025", TW[2025], TMK[2025]), ("tw2027", TW[2027], TMK[2027]),
            ("tw_all", sum(TW.values(), []), sum(TMK.values(), [])),
            ("nullelem", [None, D(2026, 2, 13)], [None])]
tzs = ["Asia/Taipei", "UTC", "Asia/Tokyo", "Asia/Kolkata", "Asia/Ho_Chi_Minh", "GMT", "America/New_York", "Europe/London",
       "Australia/Sydney", "Australia/Lord_Howe", "Pacific/Chatham", "America/Santiago", "Asia/Calcutta", "US/Eastern", "Japan",
       "Singapore", "asia/taipei", "Foo/Bar", "Asia/Taipei "]

intervals = [
  ("weekday", TS(2026,2,12,10), TS(2026,2,12,17)),
  ("weekday_us", TS(2026,2,12,10,0,0,123456), TS(2026,2,12,16,59,59,654321)),
  ("before_open", TS(2026,2,12,6), TS(2026,2,12,10)),
  ("after_close", TS(2026,2,12,17), TS(2026,2,12,23)),
  ("outside_both", TS(2026,2,12,5), TS(2026,2,12,23, 30)),
  ("lunch", TS(2026,2,12,11,30), TS(2026,2,12,13,30)),
  ("close_before_open", TS(2026,2,12,17), TS(2026,2,12,10)),
  ("same", TS(2026,2,12,10), TS(2026,2,12,10)),
  ("weekend", TS(2026,2,13,16), TS(2026,2,16,10)),
  ("fri_to_mon", TS(2026,2,6,17), TS(2026,2,9,10)),
  ("cny2026", TS(2026,2,13,17), TS(2026,2,23,10)),
  ("cny2026_full", TS(2026,2,12,9), TS(2026,2,24,18)),
  ("cny2024_makeup", TS(2024,2,7,15), TS(2024,2,19,11)),
  ("makeup2024_sat", TS(2024,2,17,8), TS(2024,2,17,20)),
  ("cny2025", TS(2025,1,24,16), TS(2025,2,3,10)),
  ("makeup2025", TS(2025,2,7,16), TS(2025,2,10,10)),
  ("cny2027", TS(2027,2,4,16), TS(2027,2,10,10)),
  ("year_boundary", TS(2025,12,31,15), TS(2026,1,2,11)),
  ("xmas_boundary", TS(2026,12,24,15), TS(2027,1,4,11)),
  ("leap", TS(2024,2,28,15), TS(2024,3,1,11)),
  ("long", TS(2026,1,5,9), TS(2026,6,30,18)),
  ("utc_input", TS(2026,2,13,9, tz=UTC), TS(2026,2,16,2, tz=UTC)),
  ("neg_offset_input", TS(2026,2,13,4, tz=dt.timezone(dt.timedelta(hours=-5))), TS(2026,2,13,20, tz=dt.timezone(dt.timedelta(hours=-5)))),
  ("exact_open", TS(2026,2,12,9), TS(2026,2,12,12)),
  ("exact_close", TS(2026,2,12,13), TS(2026,2,12,18)),
  ("null_start", None, TS(2026,2,12,18)),
  ("null_end", TS(2026,2,12,9), None),
]
for i in range(60):
    a = TS(2026, 1, 1, rng.randint(0, 23), rng.choice([0, 15, 30, 59]), rng.randint(0, 59)) + dt.timedelta(days=rng.randint(0, 400), minutes=rng.randint(0, 59))
    b = a + dt.timedelta(minutes=rng.randint(-600, 20000))
    intervals.append(("rand%02d" % i, a, b))
# DST intervals
dst_intervals = [
  ("ny_spring", dt.datetime(2026,3,6,16, tzinfo=ZoneInfo("America/New_York")), dt.datetime(2026,3,9,10, tzinfo=ZoneInfo("America/New_York"))),
  ("ny_fall", dt.datetime(2026,10,30,16, tzinfo=ZoneInfo("America/New_York")), dt.datetime(2026,11,2,10, tzinfo=ZoneInfo("America/New_York"))),
  ("london_spring", dt.datetime(2026,3,27,16, tzinfo=ZoneInfo("Europe/London")), dt.datetime(2026,3,30,10, tzinfo=ZoneInfo("Europe/London"))),
  ("sydney_fall", dt.datetime(2026,4,2,16, tzinfo=ZoneInfo("Australia/Sydney")), dt.datetime(2026,4,7,10, tzinfo=ZoneInfo("Australia/Sydney"))),
  ("santiago_fall", dt.datetime(2026,4,2,16, tzinfo=ZoneInfo("America/Santiago")), dt.datetime(2026,4,7,10, tzinfo=ZoneInfo("America/Santiago"))),
  ("chatham", dt.datetime(2026,4,2,16, tzinfo=ZoneInfo("Pacific/Chatham")), dt.datetime(2026,4,7,10, tzinfo=ZoneInfo("Pacific/Chatham"))),
]

def sla_call(fn, args, named):
    return "SELECT {S}%s(%s%s)" % (fn, ", ".join(args), "".join(", %s => %s" % kv for kv in named))

def sla_ref_args(s, e, sch, h, m, tz, nulls=()):
    pass

def check_sla_nulls(vals):
    for i, v in vals:
        if v is None:
            raise Err("argument %d must not be null" % i)

for nm, s, e in intervals:
    for sn, sch in scheds:
        for hn, h, m in hols_sla:
            if sn != "default" and hn not in ("none", "tw_all"): continue
            if hn not in ("none", "tw2026", "tw_all", "null") and sn != "default": continue
            args = [tslit(s), tslit(e)]
            named = []
            if sch is not DEF:
                named = [("work_start", tlit(sch["ws"])), ("work_end", tlit(sch["we"])), ("lunch_start", tlit(sch["ls"])), ("lunch_end", tlit(sch["le"]))]
            if hn != "none":
                named += [("holidays", darrlit(h)), ("makeup_days", darrlit(m))]
            def f(s=s, e=e, sch=sch, h=h, m=m):
                check_sla_nulls([(0, s), (1, e)])
                return sla_minutes(s, e, sch["ws"], sch["we"], sch["ls"], sch["le"], h, m, "Asia/Taipei")
            addcase("lanque_sla_minutes", "%s|%s|%s" % (nm, sn, hn), sla_call("lanque_sla_minutes", args, named), ref_of(f), "float")

# time zones and session time zones
for nm, s, e in intervals[:25] + dst_intervals:
    for tz in tzs:
        for hn, h, m in (hols_sla[2], hols_sla[6]):
            named = [("holidays", darrlit(h)), ("makeup_days", darrlit(m)), ("tz_name", q(tz))]
            def f(s=s, e=e, h=h, m=m, tz=tz):
                check_sla_nulls([(0, s), (1, e)])
                return sla_minutes(s, e, DEF["ws"], DEF["we"], DEF["ls"], DEF["le"], h, m, tz)
            sess = "America/New_York" if tz in ("America/New_York", "US/Eastern") else ("UTC" if tz == "UTC" else "Asia/Taipei")
            addcase("lanque_sla_minutes", "%s|tz=%s|%s" % (nm, tz, hn), sla_call("lanque_sla_minutes", [tslit(s), tslit(e)], named), ref_of(f), "float", setup="SET TimeZone='%s'" % sess)
# session TZ independence check for default tz
for sess in ["UTC", "America/New_York", "Australia/Lord_Howe", "Asia/Tokyo", "Pacific/Chatham"]:
    s, e = TS(2026,2,13,17), TS(2026,2,23,10)
    named = [("holidays", darrlit(TW[2026]))]
    addcase("lanque_sla_minutes", "sess=%s" % sess, sla_call("lanque_sla_minutes", [tslit(s), tslit(e)], named), ref_of(lambda: sla_minutes(s, e, DEF["ws"], DEF["we"], DEF["ls"], DEF["le"], TW[2026], [], "Asia/Taipei")), "float", setup="SET TimeZone='%s'" % sess)
# null params
for label, sql, idx in [("null_tz", "SELECT {S}lanque_sla_minutes('2026-02-13 10:00+08', '2026-02-17 10:00+08', tz_name => NULL)", 8),
                        ("null_ws", "SELECT {S}lanque_sla_minutes('2026-02-13 10:00+08', '2026-02-17 10:00+08', work_start => NULL)", 2)]:
    addcase("lanque_sla_minutes", label, sql, ("err", "argument %d must not be null" % idx), "float")

# DST gap/ambiguous with custom schedules (Sundays made workdays through makeup)
mk_sun = [D(2026,3,8), D(2026,11,1), D(2026,4,5), D(2026,10,4)]
dst_special = [
  ("gap_night", dt.datetime(2026,3,8,0, tzinfo=ZoneInfo("America/New_York")), dt.datetime(2026,3,8,6, tzinfo=ZoneInfo("America/New_York")), T(0), T(6), "America/New_York"),
  ("gap_in", dt.datetime(2026,3,8,7,30, tzinfo=UTC), dt.datetime(2026,3,8,10, tzinfo=UTC), T(2,30), T(6), "America/New_York"),
  ("amb_night", dt.datetime(2026,11,1,0, tzinfo=ZoneInfo("America/New_York")), dt.datetime(2026,11,1,6, tzinfo=ZoneInfo("America/New_York")), T(0), T(6), "America/New_York"),
  ("amb_seg", dt.datetime(2026,11,1,4, tzinfo=UTC), dt.datetime(2026,11,1,8, tzinfo=UTC), T(1,15), T(1,45), "America/New_York"),
  ("lh_fall", dt.datetime(2026,4,5,0, tzinfo=ZoneInfo("Australia/Lord_Howe")), dt.datetime(2026,4,5,6, tzinfo=ZoneInfo("Australia/Lord_Howe")), T(0), T(6), "Australia/Lord_Howe"),
  ("lh_spring", dt.datetime(2026,10,4,0, tzinfo=ZoneInfo("Australia/Lord_Howe")), dt.datetime(2026,10,4,6, tzinfo=ZoneInfo("Australia/Lord_Howe")), T(0), T(6), "Australia/Lord_Howe"),
]
for nm, s, e, ws, we, tz in dst_special:
    named = [("work_start", tlit(ws)), ("work_end", tlit(we)), ("lunch_start", tlit(T(0))), ("lunch_end", tlit(T(0))), ("makeup_days", darrlit(mk_sun)), ("tz_name", q(tz))]
    addcase("lanque_sla_minutes", nm, sla_call("lanque_sla_minutes", [tslit(s), tslit(e)], named), ref_of(lambda s=s, e=e, ws=ws, we=we, tz=tz: sla_minutes(s, e, ws, we, T(0), T(0), [], mk_sun, tz)), "float", setup="SET TimeZone='UTC'")

# ---- sla_add_minutes ----
adds = [0, 1, 30, 60, 90, 240, 480, 540, 541, 1000, 2700, 0.5, 12.3456789, -1, "NaN", "Infinity"]
starts = [("fri_eve", TS(2026,2,13,17)), ("fri_late", TS(2026,2,13,17,59,59,999999)), ("sat", TS(2026,2,14,10)), ("cny_mon", TS(2026,2,16,10)),
          ("before_open", TS(2026,2,12,7)), ("after_close", TS(2026,2,12,19)), ("lunch", TS(2026,2,12,12,30)), ("exact_close", TS(2026,2,12,18)),
          ("exact_open", TS(2026,2,12,9)), ("lunch_end", TS(2026,2,12,13)), ("nye", TS(2025,12,31,16)), ("cny2024_fri", TS(2024,2,8,16)),
          ("makeup2024", TS(2024,2,16,17)), ("us", TS(2026,2,12,10,0,0,1))]
for i in range(30):
    starts.append(("rand%02d" % i, TS(2026, 1, 1, rng.randint(0, 23), rng.randint(0, 59)) + dt.timedelta(days=rng.randint(0, 380))))
def add_ref(s, a, sch, h, m, tz):
    if isinstance(a, str): raise Err("lanque: add_minutes must be finite and >= 0")
    r = sla_add(s, a, sch["ws"], sch["we"], sch["ls"], sch["le"], h, m, tz)
    return r
for sn_, s in starts:
    for a in adds:
        for hn, h, m in (hols_sla[0], hols_sla[2], hols_sla[6]):
            named = [] if hn == "none" else [("holidays", darrlit(h)), ("makeup_days", darrlit(m))]
            addcase("lanque_sla_add_minutes", "%s|%s|%s" % (sn_, a, hn), sla_call("lanque_sla_add_minutes", [tslit(s), flit(a)], named),
                    ref_of(lambda s=s, a=a, h=h, m=m: add_ref(s, a, DEF, h, m, "Asia/Taipei")), "ts_us")
for sn_, s in starts[:14]:
    for a in [60, 480, 1500]:
        for sch_n, sch in scheds[1:]:
            named = [("work_start", tlit(sch["ws"])), ("work_end", tlit(sch["we"])), ("lunch_start", tlit(sch["ls"])), ("lunch_end", tlit(sch["le"])), ("holidays", darrlit(TW[2026]))]
            addcase("lanque_sla_add_minutes", "%s|%s|%s" % (sn_, a, sch_n), sla_call("lanque_sla_add_minutes", [tslit(s), flit(a)], named),
                    ref_of(lambda s=s, a=a, sch=sch: add_ref(s, a, sch, TW[2026], [], "Asia/Taipei")), "ts_us")
for sn_, s in starts[:12] + [(n, a_) for n, a_, b_ in dst_intervals]:
    for a in [30, 150, 600, 2000]:
        for tz in tzs:
            named = [("holidays", darrlit(sum(TW.values(), []))), ("makeup_days", darrlit(sum(TMK.values(), []))), ("tz_name", q(tz))]
            addcase("lanque_sla_add_minutes", "%s|%s|tz=%s" % (sn_, a, tz), sla_call("lanque_sla_add_minutes", [tslit(s), flit(a)], named),
                    ref_of(lambda s=s, a=a, tz=tz: add_ref(s, a, DEF, sum(TW.values(), []), sum(TMK.values(), []), tz)), "ts_us", setup="SET TimeZone='UTC'")
for nm, s, e, ws, we, tz in dst_special:
    for a in [30, 90, 150, 200, 330]:
        st = s if nm != "gap_in" else dt.datetime(2026,3,8,5, tzinfo=UTC)
        named = [("work_start", tlit(ws)), ("work_end", tlit(we)), ("lunch_start", tlit(T(0))), ("lunch_end", tlit(T(0))), ("makeup_days", darrlit(mk_sun)), ("tz_name", q(tz))]
        addcase("lanque_sla_add_minutes", "%s|%s" % (nm, a), sla_call("lanque_sla_add_minutes", [tslit(st), flit(a)], named),
                ref_of(lambda st=st, a=a, ws=ws, we=we, tz=tz: add_ref(st, a, dict(ws=ws, we=we, ls=T(0), le=T(0)), [], mk_sun, tz)), "ts_us", setup="SET TimeZone='UTC'")
for sess in ["UTC", "America/New_York", "Australia/Lord_Howe"]:
    s = TS(2026,2,13,17)
    addcase("lanque_sla_add_minutes", "sess=%s" % sess, sla_call("lanque_sla_add_minutes", [tslit(s), flit(600)], [("holidays", darrlit(TW[2026]))]),
            ref_of(lambda: add_ref(s, 600, DEF, TW[2026], [], "Asia/Taipei")), "ts_us", setup="SET TimeZone='%s'" % sess)
addcase("lanque_sla_add_minutes", "null_add", "SELECT {S}lanque_sla_add_minutes('2026-02-13 10:00+08', NULL)", ("err", "argument 1 must not be null"), "ts_us")
addcase("lanque_sla_add_minutes", "null_start", "SELECT {S}lanque_sla_add_minutes(NULL, 10)", ("err", "argument 0 must not be null"), "ts_us")

# ---- is_working_time ----
points = [("t1000", TS(2026,2,12,10)), ("open", TS(2026,2,12,9)), ("before_open", TS(2026,2,12,8,59,59,999999)), ("close", TS(2026,2,12,18)),
          ("before_close", TS(2026,2,12,17,59,59,999999)), ("lunch", TS(2026,2,12,12,30)), ("lunch_start", TS(2026,2,12,12)), ("lunch_end", TS(2026,2,12,13)),
          ("sat", TS(2026,2,14,10)), ("sun", TS(2026,2,15,10)), ("cny", TS(2026,2,17,10)), ("makeup2024", TS(2024,2,17,10)), ("makeup2025", TS(2025,2,8,10)),
          ("nye", TS(2026,1,1,10)), ("utc", TS(2026,2,13,2, tz=UTC)), ("xmas", TS(2026,12,25,10))]
for i in range(60):
    points.append(("rand%02d" % i, TS(2026, 1, 1, rng.randint(0, 23), rng.randint(0, 59), rng.randint(0, 59)) + dt.timedelta(days=rng.randint(0, 400))))
for pn, p in points:
    for sn, sch in scheds:
        for hn, h, m in (hols_sla[0], hols_sla[2], hols_sla[6], hols_sla[3]):
            if sn != "default" and hn != "tw_all": continue
            named = []
            if sch is not DEF:
                named = [("work_start", tlit(sch["ws"])), ("work_end", tlit(sch["we"])), ("lunch_start", tlit(sch["ls"])), ("lunch_end", tlit(sch["le"]))]
            if hn != "none":
                named += [("holidays", darrlit(h)), ("makeup_days", darrlit(m))]
            addcase("lanque_is_working_time", "%s|%s|%s" % (pn, sn, hn), sla_call("lanque_is_working_time", [tslit(p)], named),
                    ref_of(lambda p=p, sch=sch, h=h, m=m: is_working(p, sch["ws"], sch["we"], sch["ls"], sch["le"], h, m, "Asia/Taipei")), "bool")
for pn, p in points[:16] + [(n, a_) for n, a_, b_ in dst_intervals] + [("gap", dt.datetime(2026,3,8,7,30, tzinfo=UTC)), ("amb1", dt.datetime(2026,11,1,5,30, tzinfo=UTC)), ("amb2", dt.datetime(2026,11,1,6,30, tzinfo=UTC))]:
    for tz in tzs:
        named = [("holidays", darrlit(sum(TW.values(), []))), ("makeup_days", darrlit(sum(TMK.values(), []) + mk_sun)), ("tz_name", q(tz))]
        addcase("lanque_is_working_time", "%s|tz=%s" % (pn, tz), sla_call("lanque_is_working_time", [tslit(p)], named),
                ref_of(lambda p=p, tz=tz: is_working(p, DEF["ws"], DEF["we"], DEF["ls"], DEF["le"], sum(TW.values(), []), sum(TMK.values(), []) + mk_sun, tz)), "bool", setup="SET TimeZone='UTC'")
for pn, p, ws, we in [("amb1", dt.datetime(2026,11,1,5,30, tzinfo=UTC), T(1,15), T(1,45)), ("amb2", dt.datetime(2026,11,1,6,30, tzinfo=UTC), T(1,15), T(1,45)), ("ambmid", dt.datetime(2026,11,1,6,0, tzinfo=UTC), T(0), T(6))]:
    named = [("work_start", tlit(ws)), ("work_end", tlit(we)), ("lunch_start", tlit(T(0))), ("lunch_end", tlit(T(0))), ("makeup_days", darrlit(mk_sun)), ("tz_name", q("America/New_York"))]
    addcase("lanque_is_working_time", "%s|ambsched" % pn, sla_call("lanque_is_working_time", [tslit(p)], named),
            ref_of(lambda p=p, ws=ws, we=we: is_working(p, ws, we, T(0), T(0), [], mk_sun, "America/New_York")), "bool", setup="SET TimeZone='UTC'")
addcase("lanque_is_working_time", "null", "SELECT {S}lanque_is_working_time(NULL)", ("err", "argument 0 must not be null"), "bool")

# ---- breach ----
for nm, s, e in intervals[:25] + intervals[27:47]:
    for tgt in [0, 60, 240, 480, 1000, "NaN", "Infinity", "-Infinity", -50]:
        named = [("holidays", darrlit(TW[2026])), ("makeup_days", darrlit(TMK[2026]))]
        def f(s=s, e=e, tgt=tgt):
            check_sla_nulls([(0, s), (1, e)])
            used = sla_minutes(s, e, DEF["ws"], DEF["we"], DEF["ls"], DEF["le"], TW[2026], TMK[2026], "Asia/Taipei")
            t = float(tgt) if isinstance(tgt, str) else tgt
            return rust_max0(used - t)
        addcase("lanque_sla_breach_minutes", "%s|%s" % (nm, tgt), sla_call("lanque_sla_breach_minutes", [tslit(s), tslit(e), flit(tgt)], named), ref_of(f), "float")
addcase("lanque_sla_breach_minutes", "null_target", "SELECT {S}lanque_sla_breach_minutes('2026-02-13 10:00+08', '2026-02-13 17:00+08', NULL)", ("err", "argument 2 must not be null"), "float")

# ---------------- range cases ----------------
def R(lo, hi, li=True, ui=False, empty=False):
    return {"lo": lo, "hi": hi, "li": li, "ui": ui, "empty": empty}
MIN = 60 * 1000000
def U(y, mo, d, h=0, mi=0, s=0, us=0):
    return ts_us(dt.datetime(y, mo, d, h, mi, s, us, tzinfo=UTC))
B = U(2026, 1, 5)
H = 3600 * 1000000
range_sets = {
 "empty_array": [],
 "one": [R(B, B + 4*H)],
 "disjoint": [R(B + 10*H, B + 12*H), R(B, B + 2*H), R(B + 5*H, B + 6*H)],
 "overlap": [R(B, B + 4*H), R(B + 2*H, B + 6*H)],
 "adjacent": [R(B, B + 2*H), R(B + 2*H, B + 3*H)],
 "contained": [R(B, B + 10*H), R(B + 2*H, B + 3*H)],
 "duplicates": [R(B, B + 2*H), R(B, B + 2*H)],
 "with_empty": [R(B, B, empty=True), R(B, B + H), R(None, None, empty=True)],
 "with_null_elem": [R(B, B + H), None, R(B + H, B + 2*H)],
 "only_empty": [R(B, B, empty=True)],
 "inclusive_upper": [R(B, B + H, ui=True), R(B + H, B + 2*H, li=False)],
 "exclusive_lower": [R(B, B + H, li=False), R(B + H, B + 2*H, li=False, ui=True)],
 "unbounded_lo": [R(None, B), R(B + H, B + 2*H)],
 "unbounded_hi": [R(B, None), R(B - 5*H, B - 4*H)],
 "unbounded_both": [R(None, None)],
 "touch_micro": [R(B, B + H), R(B + H + 1, B + 2*H)],
 "weekend_downtime": [R(U(2026,2,13,9), U(2026,2,13,12)), R(U(2026,2,13,11), U(2026,2,14,3)), R(U(2026,2,16,1), U(2026,2,16,9))],
}
for i in range(40):
    n = rng.randint(0, 8)
    lst = []
    for j in range(n):
        a = B + rng.randint(-48, 96) * H + rng.choice([0, 1, 1800 * 1000000])
        b = a + rng.randint(0, 20) * H
        lst.append(R(a, b, li=rng.random() > 0.2, ui=rng.random() > 0.7))
    if rng.random() < 0.15: lst.append(None)
    range_sets["rand%02d" % i] = lst

def spans_of(lst):
    return [span(r) for r in lst if span(r) is not None]
for nm, lst in range_sets.items():
    addcase("lanque_range_merge", nm, "SELECT {S}lanque_range_merge(%s)" % rarrlit(lst), ("ok", merge(spans_of(lst))), "ranges")
    addcase("lanque_range_total_seconds", nm, "SELECT {S}lanque_range_total_seconds(%s)" % rarrlit(lst), ("ok", total_seconds(spans_of(lst))), "float")
addcase("lanque_range_merge", "null", "SELECT {S}lanque_range_merge(NULL)", ("null", None), "ranges")
addcase("lanque_range_total_seconds", "null", "SELECT {S}lanque_range_total_seconds(NULL)", ("null", None), "float")

bases = {"normal": R(B, B + 24*H), "empty": R(B, B, empty=True), "unbounded": R(None, None), "unbounded_lo": R(None, B + 5*H),
         "inclusive": R(B, B + 10*H, ui=True), "excl_lower": R(B, B + 10*H, li=False), "unbounded_hi": R(B, None)}
for bn, base in bases.items():
    for nm, lst in range_sets.items():
        if nm.startswith("rand") and bn != "normal": continue
        addcase("lanque_range_subtract", "%s|%s" % (bn, nm), "SELECT {S}lanque_range_subtract(%s, %s)" % (rlit(base), rarrlit(lst)), ("ok", subtract(span(base), spans_of(lst))), "ranges")
        addcase("lanque_range_gaps", "%s|%s" % (bn, nm), "SELECT {S}lanque_range_gaps(%s, %s)" % (rarrlit(lst), rlit(base)), ("ok", subtract(span(base), spans_of(lst))), "ranges")
addcase("lanque_range_subtract", "null_base", "SELECT {S}lanque_range_subtract(NULL, '{}')", ("null", None), "ranges")

names = list(range_sets)
for i, n1 in enumerate(names):
    for n2 in names[i % 3::4]:
        a = spans_of(range_sets[n1]); b = spans_of(range_sets[n2])
        addcase("lanque_range_overlap_seconds", "%s|%s" % (n1, n2), "SELECT {S}lanque_range_overlap_seconds(%s, %s)" % (rarrlit(range_sets[n1]), rarrlit(range_sets[n2])), ("ok", overlap_seconds(a, b)), "float")

# 0.1.2: NULL arguments that are not allowed raise
#   <function_name>: argument "<param>" must not be NULL
# (SQLSTATE 22004). Map the reference message "argument N must not be null" to that form.
_NULL_ARG_NAMES = {
    "lanque_is_business_day": ["d", "holidays", "makeup_days"],
    "lanque_add_business_days": ["d", "n", "holidays", "makeup_days"],
    "lanque_business_days_between": ["start_d", "end_d", "holidays", "makeup_days"],
    "lanque_next_business_day": ["d", "holidays", "makeup_days"],
    "lanque_month_end_business_day": ["year", "month", "holidays", "makeup_days"],
    "lanque_business_days_series": ["start_d", "end_d", "holidays", "makeup_days"],
    "lanque_sla_minutes": ["start_ts", "end_ts", "work_start", "work_end", "lunch_start", "lunch_end", "holidays", "makeup_days", "tz_name"],
    "lanque_sla_add_minutes": ["start_ts", "add_minutes", "work_start", "work_end", "lunch_start", "lunch_end", "holidays", "makeup_days", "tz_name"],
    "lanque_is_working_time": ["ts", "work_start", "work_end", "lunch_start", "lunch_end", "holidays", "makeup_days", "tz_name"],
    "lanque_sla_breach_minutes": ["start_ts", "end_ts", "target_minutes", "work_start", "work_end", "lunch_start", "lunch_end", "holidays", "makeup_days", "tz_name"],
}
import re as _re
for _c in CASES:
    _st, _v = _c["ref"]
    if _st == "err":
        _m = _re.fullmatch(r"argument (\d+) must not be null", _v)
        if _m:
            _c["ref"] = ("err", '%s: argument "%s" must not be NULL' % (_c["fn"], _NULL_ARG_NAMES[_c["fn"]][int(_m.group(1))]))

# ---------------- run against PostgreSQL ----------------
import sys, re
def run_side(schema):
    out = {}
    groups = {}
    for i, c in enumerate(CASES):
        c["i"] = i
        groups.setdefault(c["setup"] or "SET TimeZone='Asia/Taipei'", []).append(c)
    for setup, cs in groups.items():
        sql = ["SET statement_timeout = '120s';", "SET temp_file_limit = '1GB';", setup + ";", "SET datestyle = 'ISO, YMD';",
               "CREATE TEMP TABLE lanque_oracle_out (i int, status text, v text);",
               "CREATE FUNCTION pg_temp.ev(i int, q text) RETURNS void LANGUAGE plpgsql AS $e$ DECLARE v text; BEGIN EXECUTE q INTO v; INSERT INTO lanque_oracle_out VALUES (i, CASE WHEN v IS NULL THEN 'NULL' ELSE 'OK' END, v); EXCEPTION WHEN others THEN INSERT INTO lanque_oracle_out VALUES (i, 'ERR', SQLERRM); END $e$;"]
        for c in cs:
            q_ = c["sql"].replace("{S}", schema + ".")
            sql.append("SELECT pg_temp.ev(%d, %s);" % (c["i"], q(q_)))
        sql.append("SELECT i, status, coalesce(v, '') FROM lanque_oracle_out ORDER BY i;")
        so, se = psql("\n".join(sql))
        if se.strip():
            sys.stderr.write(se)
        for line in so.splitlines():
            parts = line.split("\t")
            if len(parts) >= 3 and parts[0].isdigit():
                out[int(parts[0])] = (parts[1], "\t".join(parts[2:]))
    return out

rust = run_side(A.rust_schema) if A.rust_schema != "none" else {}
port = run_side(A.port_schema)

# ---------------- normalization ----------------
def _doy(y, m, d):
    leap = (y % 4 == 0 and (y % 100 != 0 or y % 400 == 0))
    ml = [31, 29 if leap else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    return sum(ml[:m-1]) + d - 1

def parse_date_days(s):
    s = s.strip()
    try:
        return _parse_date_days(s)
    except Exception:
        raise ValueError("bad date %r" % s)
def _parse_date_days(s):
    if s == "infinity": return I32MAX
    if s == "-infinity": return I32MIN
    bc = s.endswith(" BC")
    if bc: s = s[:-3]
    y, m, d = [int(x) for x in s.split("-")]
    if bc: y = 1 - y
    if y >= 1:
        return dt.date(y, m, d).toordinal() - D0.toordinal()
    # proleptic days for year < 1
    # proleptic Gregorian day count (Rata Die: 0001-01-01 = 1)
    days = 0
    for yy in range(y, 1):
        days += 366 if (yy % 4 == 0 and (yy % 100 != 0 or yy % 400 == 0)) else 365
    return -days + (dt.date(y, m, d).toordinal() - dt.date(y, 1, 1).toordinal() if y >= 1 else _doy(y, m, d)) + dt.date(1, 1, 1).toordinal() - D0.toordinal()

def parse_array(s):
    s = s.strip()
    if s == "": return None
    if s == "{}": return []
    inner = s[1:-1]
    items = []; cur = ""; inq = False; i = 0
    while i < len(inner):
        ch = inner[i]
        if ch == "\\" and inq:
            cur += inner[i+1]; i += 2; continue
        if ch == '"':
            inq = not inq; i += 1; continue
        if ch == "," and not inq:
            items.append(cur); cur = ""; i += 1; continue
        cur += ch; i += 1
    items.append(cur)
    return items

def parse_ts_us(s):
    s = s.strip()
    if s == "infinity": return 2**63 - 1
    if s == "-infinity": return -2**63
    m = re.match(r"^(\d+)-(\d+)-(\d+) (\d+):(\d+):(\d+)(?:\.(\d+))?([+-])(\d+)(?::(\d+))?(?::(\d+))?$", s)
    if not m: raise ValueError("bad tstz " + s)
    y, mo, d, h, mi, se = [int(m.group(k)) for k in range(1, 7)]
    us = int((m.group(7) or "0").ljust(6, "0"))
    off = int(m.group(9)) * 3600 + int(m.group(10) or 0) * 60 + int(m.group(11) or 0)
    if m.group(8) == "-": off = -off
    t = dt.datetime(y, mo, d, h, mi, se, us, tzinfo=dt.timezone(dt.timedelta(seconds=off)))
    return ts_us(t)

def parse_range(s):
    s = s.strip()
    if s == "empty": return {"empty": True}
    li = s[0] == "["; ui = s[-1] == "]"
    inner = s[1:-1]
    # split at comma outside quotes
    inq = False; pos = None
    for i, ch in enumerate(inner):
        if ch == '"': inq = not inq
        elif ch == "," and not inq: pos = i; break
    lo_s = inner[:pos].strip('"'); hi_s = inner[pos+1:].strip('"')
    return {"lo": parse_ts_us(lo_s) if lo_s else None, "hi": parse_ts_us(hi_s) if hi_s else None, "li": li, "ui": ui}

def normalize(kind, st, v):
    """returns ('err', msg) | ('null', None) | ('ok', value)"""
    if st == "ERR": return ("err", v)
    if (st == "NULL" or st is None) and kind == "date_i_arr" and (c["fn"] == "lanque_business_days_series"): return ("ok", [])
    if st == "NULL" or st is None: return ("null", None)
    if kind == "bool": return ("ok", v in ("t", "true"))
    if kind == "int": return ("ok", int(v))
    if kind == "float": return ("ok", float(v))
    if kind == "date_i": return ("ok", parse_date_days(v))
    if kind == "date_i_arr":
        a = parse_array(v)
        return ("null", None) if a is None else ("ok", [parse_date_days(x) for x in a])
    if kind == "ts_us": return ("ok", parse_ts_us(v))
    if kind == "ranges":
        a = parse_array(v)
        return ("null", None) if a is None else ("ok", [span(parse_range(x)) for x in a])
    raise ValueError(kind)

def ref_norm(c):
    st, val = c["ref"]
    if st == "ok" and c["kind"] == "ts_us" and isinstance(val, dt.datetime):
        val = ts_us(val)
    return (st, val)

def cmp(kind, a, b):
    """returns (equal, abs_err)"""
    if a[0] != b[0]: return (False, None)
    if a[0] != "ok": return (True, None) if (a[0] == "null" or a[1] == b[1]) else (False, None)
    if kind == "float":
        x, y = a[1], b[1]
        if math.isnan(x) and math.isnan(y): return (True, 0.0)
        if math.isinf(x) or math.isinf(y): return (x == y, 0.0 if x == y else float("inf"))
        return (x == y, abs(x - y))
    if kind == "ts_us":
        return (a[1] == b[1], abs(a[1] - b[1]))
    return (a[1] == b[1], None)

import collections
stats = collections.OrderedDict()
fails = []
rows = []
for c in CASES:
    i = c["i"]; fn = c["fn"]; kind = c["kind"]
    ref = ref_norm(c)
    r = normalize(kind, *rust[i]) if i in rust else ("missing", None)
    p = normalize(kind, *port[i]) if i in port else ("missing", None)
    s = stats.setdefault(fn, dict(cases=0, py_rust=0, py_port=0, rust_port=0, max_py_port=0.0, max_rust_port=0.0, max_py_rust=0.0))
    s["cases"] += 1
    e1, d1 = cmp(kind, ref, r)
    e2, d2 = cmp(kind, ref, p)
    e3, d3 = cmp(kind, r, p)
    s["py_rust"] += e1; s["py_port"] += e2; s["rust_port"] += e3
    for key, dd in (("max_py_rust", d1), ("max_py_port", d2), ("max_rust_port", d3)):
        if dd is not None and dd > s[key]: s[key] = dd
    if not (e1 and e2 and e3):
        fails.append((i, fn, c["key"], ref, r, p, rust.get(i), port.get(i)))
    rows.append((i, fn, c["key"], c["sql"], ref, rust.get(i), port.get(i)))

os.makedirs(A.outdir, exist_ok=True)
with open(os.path.join(A.outdir, "oracle_%s_summary.tsv" % A.tag), "w") as f:
    f.write("function\tcases\tpy_vs_rust_pass\tpy_vs_portable_pass\trust_vs_portable_pass\tmax_abs_err_py_rust\tmax_abs_err_py_portable\tmax_abs_err_rust_portable\n")
    T = collections.Counter()
    for fn, s in stats.items():
        f.write("\t".join(str(x) for x in [fn, s["cases"], s["py_rust"], s["py_port"], s["rust_port"], s["max_py_rust"], s["max_py_port"], s["max_rust_port"]]) + "\n")
        for k in ("cases", "py_rust", "py_port", "rust_port"): T[k] += s[k]
    f.write("\t".join(str(x) for x in ["TOTAL", T["cases"], T["py_rust"], T["py_port"], T["rust_port"], "", "", ""]) + "\n")
with open(os.path.join(A.outdir, "oracle_%s_failures.tsv" % A.tag), "w") as f:
    f.write("i\tfunction\tkey\tpython_ref\trust_norm\tportable_norm\trust_raw\tportable_raw\n")
    for x in fails:
        f.write("\t".join(repr(y) if not isinstance(y, (int, str)) else str(y) for y in x) + "\n")
with open(os.path.join(A.outdir, "oracle_%s_outputs.tsv" % A.tag), "w") as f:
    f.write("i\tfunction\tkey\tsql\tpython_ref\trust_status\trust_value\tportable_status\tportable_value\n")
    for i, fn, key, sql, ref, rr, pp in rows:
        rr = rr or ("missing", ""); pp = pp or ("missing", "")
        f.write("\t".join([str(i), fn, key, sql.replace("\t", " "), repr(ref), rr[0], rr[1].replace("\t", " "), pp[0], pp[1].replace("\t", " ")]) + "\n")
cases_json = [dict(i=c["i"], fn=c["fn"], key=c["key"], kind=c["kind"], sql=c["sql"], setup=c["setup"], ref=repr(ref_norm(c)),
                   rust=list(rust.get(c["i"], ("missing", ""))), portable=list(port.get(c["i"], ("missing", "")))) for c in CASES]
json.dump(cases_json, open(os.path.join(A.outdir, "oracle_%s_cases.json" % A.tag), "w"), indent=0)
print(open(os.path.join(A.outdir, "oracle_%s_summary.tsv" % A.tag)).read())
print("failures:", len(fails))
