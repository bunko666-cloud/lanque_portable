# Base R reference oracle for lanque_portable (no packages).
# Reads results/r_oracle_<tag>_input.tsv (made by export_cases_for_r.py), recomputes each case in base R and
# compares with the Python reference, Rust lanque and lanque_portable outputs.
# usage: Rscript r_oracle_lanque.R TAG [RESULTSDIR] [TESTSDIR]
args <- commandArgs(trailingOnly = TRUE)
tag <- if (length(args) >= 1) args[1] else "plain_pg19"
rd <- if (length(args) >= 2) args[2] else "results"
td <- if (length(args) >= 3) args[3] else "tests"
inp <- read.delim(file.path(rd, sprintf("r_oracle_%s_input.tsv", tag)), sep = "\t", quote = "", stringsAsFactors = FALSE, colClasses = "character")
tzmap <- {
  j <- readLines(file.path(td, "chrono_to_pg_tz_map.json"), warn = FALSE)
  j <- gsub('[{}"]', '', j); j <- j[grepl(':', j)]
  kv <- strsplit(sub(',$', '', trimws(j)), ':')
  setNames(vapply(kv, function(x) trimws(x[2]), ''), vapply(kv, function(x) trimws(x[1]), ''))
}

D0 <- as.Date("2000-01-01")
DAY <- 86400000000
I32MIN <- -2147483648; I32MAX <- 2147483647
HOL <- list("2024" = c("01-01","02-08","02-09","02-10","02-11","02-12","02-13","02-14","02-28","04-04","04-05","06-10","09-17","10-10"),
            "2025" = c("01-01","01-25","01-26","01-27","01-28","01-29","01-30","01-31","02-01","02-02","02-28","04-03","04-04","05-30","05-31","10-06","10-10"),
            "2026" = c("01-01","02-16","02-17","02-18","02-19","02-20","02-27","02-28","04-03","04-04","04-05","04-06","05-01","06-19","09-25","09-28","10-09","10-10","10-26","12-25"),
            "2027" = c("01-01","02-05","02-06","02-07","02-08","02-09","02-28","03-01","04-04","04-05","05-01","06-09","09-15","09-28","10-10","10-11","10-25","12-25"))
MK <- list("2024" = "02-17", "2025" = "02-08")
FIXED <- c("Asia/Taipei" = 28800, "Asia/Shanghai" = 28800, "Asia/Singapore" = 28800, "Asia/Hong_Kong" = 28800, "Asia/Manila" = 28800,
           "UTC" = 0, "Etc/UTC" = 0, "GMT" = 0, "Asia/Tokyo" = 32400, "Asia/Seoul" = 32400, "Asia/Bangkok" = 25200, "Asia/Ho_Chi_Minh" = 25200,
           "Asia/Jakarta" = 25200, "Asia/Kolkata" = 19800)

err <- function(msg) structure(list(status = "err", msg = msg), class = "lanque_err")
is_err <- function(x) inherits(x, "lanque_err")
nullres <- function() structure(list(status = "null"), class = "lanque_null")

unq <- function(s) { s <- trimws(s); if (grepl("^'", s)) { s <- sub("^'", "", sub("'(::[a-z0-9 ]+(\\[\\])?)?$", "", s)); s <- gsub("''", "'", s) }; s }
is_null <- function(s) grepl("^NULL", trimws(s))
leap <- function(yy) (yy %% 4 == 0 & (yy %% 100 != 0 | yy %% 400 == 0))
doy <- function(y, m, d) { ml <- c(31, if (leap(y)) 29 else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31); (if (m > 1) sum(ml[seq_len(m - 1)]) else 0) + d - 1 }
days_since_2000 <- function(y, m, d) {
  if (y >= 1) return(as.numeric(as.Date(sprintf("%04d-%02d-%02d", y, m, d))) - as.numeric(D0))
  days <- 0
  for (yy in y:0) days <- days + if (leap(yy)) 366 else 365
  -days + doy(y, m, d) + as.numeric(as.Date("0001-01-01")) - as.numeric(D0)
}
parse_date <- function(s) {
  if (is_null(s)) return(NA)
  v <- unq(s)
  if (v == "infinity") return(I32MAX)
  if (v == "-infinity") return(I32MIN)
  bc <- grepl(" BC$", v); v <- sub(" BC$", "", v)
  p <- as.numeric(strsplit(v, "-")[[1]])
  y <- if (bc) 1 - p[1] else p[1]
  days_since_2000(y, p[2], p[3])
}
split_top <- function(s, sep = ",") {
  out <- c(); cur <- ""; depth <- 0; inq <- FALSE; chars <- strsplit(s, "")[[1]]
  for (ch in chars) {
    if (ch == "'" || ch == '"') inq <- !inq
    if (!inq && ch %in% c("[", "{", "(")) depth <- depth + 1
    if (!inq && ch %in% c("]", "}", ")")) depth <- depth - 1
    if (!inq && ch == sep && depth == 0) { out <- c(out, cur); cur <- ""; next }
    cur <- paste0(cur, ch)
  }
  c(out, cur)
}
parse_date_arr <- function(s) {
  if (is_null(s)) return(numeric(0))
  v <- unq(s)
  if (v == "{}") return(numeric(0))
  inner <- substring(v, 2, nchar(v) - 1)
  items <- trimws(split_top(inner))
  items <- items[items != "NULL"]
  if (length(items) == 0) return(numeric(0))
  vapply(items, function(x) parse_date(x), 0)
}
parse_int <- function(s) { if (is_null(s)) return(NA); as.numeric(sub("::int$", "", trimws(s))) }
parse_float <- function(s) { if (is_null(s)) return(NA); v <- unq(s); if (!grepl("^'", trimws(s))) v <- sub("::float8$", "", trimws(s)); if (v %in% c("NaN", "nan")) return(NaN); if (v %in% c("Infinity", "inf")) return(Inf); if (v %in% c("-Infinity", "-inf")) return(-Inf); as.numeric(v) }
parse_time_us <- function(s) {
  if (is_null(s)) return(NA)
  v <- unq(s)
  if (v == "24:00" || v == "24:00:00") return(0)
  p <- strsplit(v, ":")[[1]]
  h <- as.numeric(p[1]); m <- as.numeric(p[2]); sec <- if (length(p) >= 3) as.numeric(p[3]) else 0
  round(((h * 60 + m) * 60 + sec) * 1e6)
}
EPOCH2000 <- as.numeric(as.POSIXct("2000-01-01 00:00:00", tz = "UTC"))
ts_text_to_us <- function(v) {
  if (v == "infinity") return(2^63 - 1)
  if (v == "-infinity") return(-2^63)
  m <- regmatches(v, regexec("^(-?[0-9]+)-([0-9]+)-([0-9]+)[ ]([0-9]+):([0-9]+):([0-9]+)(\\.[0-9]+)?([+-][0-9]+)(:([0-9]+))?", v))[[1]]
  if (length(m) == 0) stop(paste("bad ts", v))
  frac <- if (nzchar(m[8])) as.numeric(m[8]) else 0
  offh <- as.numeric(m[9])
  off <- offh * 3600 + if (!is.na(m[11]) && nzchar(m[11])) sign(offh) * as.numeric(m[11]) * 60 else 0
  base <- as.numeric(as.POSIXct(sprintf("%s-%s-%s %s:%s:%s", m[2], m[3], m[4], m[5], m[6], m[7]), tz = "UTC"))
  round((base - off - EPOCH2000) * 1e6 + frac * 1e6)
}
parse_ts_us <- function(s) { if (is_null(s)) return(NA); ts_text_to_us(unq(s)) }
parse_range <- function(s) {
  s <- trimws(s)
  if (is_null(s)) return(NULL)
  v <- unq(s)
  if (startsWith(v, '"') && endsWith(v, '"')) v <- substring(v, 2, nchar(v) - 1)
  if (v == "empty") return(list(empty = TRUE))
  li <- startsWith(v, "["); ui <- endsWith(v, "]")
  inner <- substring(v, 2, nchar(v) - 1)
  parts <- split_top(inner)
  lo <- gsub('"', '', parts[1]); hi <- gsub('"', '', parts[2])
  list(empty = FALSE, li = li, ui = ui, lo = if (nzchar(lo)) ts_text_to_us(lo) else NA, hi = if (nzchar(hi)) ts_text_to_us(hi) else NA)
}
parse_range_arr <- function(s) {
  if (is_null(s)) return(NULL)
  v <- unq(s)
  if (v == "{}") return(list())
  inner <- substring(v, 2, nchar(v) - 1)
  items <- split_top(inner)
  lapply(items, function(x) if (trimws(x) == "NULL") NULL else parse_range(x))
}
span <- function(r) {
  if (is.null(r) || isTRUE(r$empty)) return(NULL)
  lo <- if (is.na(r$lo)) -2^63 else if (!r$li) min(r$lo + 1, 2^63 - 1) else r$lo
  hi <- if (is.na(r$hi)) 2^63 - 1 else if (r$ui) min(r$hi + 1, 2^63 - 1) else r$hi
  if (lo >= hi) return(NULL)
  c(lo, hi)
}
spans_of <- function(lst) { out <- list(); for (r in lst) { s <- span(r); if (!is.null(s)) out[[length(out) + 1]] <- s }; out }
merge_spans <- function(sp) {
  if (length(sp) == 0) return(list())
  ord <- order(vapply(sp, '[', 0, 1), vapply(sp, '[', 0, 2))
  sp <- sp[ord]; out <- list(sp[[1]])
  if (length(sp) > 1) for (k in 2:length(sp)) {
    s <- sp[[k]]; last <- out[[length(out)]]
    if (s[1] <= last[2]) { if (s[2] > last[2]) out[[length(out)]] <- c(last[1], s[2]) } else out[[length(out) + 1]] <- s
  }
  out
}
subtract_spans <- function(base, cuts) {
  if (is.null(base)) return(list())
  m <- merge_spans(cuts); out <- list(); cur <- base[1]
  for (c in m) {
    if (c[2] <= cur) next
    if (c[1] >= base[2]) break
    if (c[1] > cur) out[[length(out) + 1]] <- c(cur, c[1])
    cur <- min(c[2], base[2])
    if (cur >= base[2]) break
  }
  if (cur < base[2]) out[[length(out) + 1]] <- c(cur, base[2])
  out
}

wd <- function(d) (d + 5) %% 7
is_bd <- function(d, h, m) { if (d %in% h) return(FALSE); if (d %in% m) return(TRUE); wd(d) < 5 }
wrap32 <- function(x) { x <- x %% 2^32; ifelse(x >= 2^31, x - 2^32, x) }
bd_between <- function(s, e, h, m) {
  if (s > e) return(-bd_between(e, s, h, m))
  total <- e - s + 1; fw <- total %/% 7; rem <- total %% 7
  cnt <- fw * 5; swd <- wd(s)
  if (rem > 0) for (i in 0:(rem - 1)) if ((swd + i) %% 7 < 5) cnt <- cnt + 1
  if (length(h)) for (idx in seq_along(h)) { x <- h[idx]; prev <- if (idx > 1) h[seq_len(idx - 1)] else numeric(0); if (x >= s && x <= e && wd(x) < 5 && !(x %in% prev)) cnt <- cnt - 1 }
  if (length(m)) for (idx in seq_along(m)) { x <- m[idx]; prev <- if (idx > 1) m[seq_len(idx - 1)] else numeric(0); if (x >= s && x <= e && wd(x) >= 5 && !(x %in% h) && !(x %in% prev)) cnt <- cnt + 1 }
  wrap32(cnt)
}
floor_div <- function(a, b) floor(a / b)
segments <- function(ws, we, ls, le) {
  if (ws >= we) return(list())
  if (ls < le && ls > ws && le < we) return(list(c(ws, ls), c(le, we)))
  list(c(ws, we))
}
offset_at <- function(utc_sec, tz) {
  z <- as.numeric(format(as.POSIXlt(utc_sec, origin = "1970-01-01", tz = tz), "%z"))
  hh <- trunc(z / 100); mm <- abs(z) %% 100
  hh * 3600 + sign(hh) * mm * 60
}
local_to_utc_us <- function(local_us, tz) {
  lsec <- EPOCH2000 + local_us / 1e6
  cands <- c()
  for (probe in c(lsec - 2 * 86400, lsec, lsec + 2 * 86400)) {
    off <- offset_at(probe, tz)
    cand <- lsec - off
    if (abs((cand + offset_at(cand, tz)) - lsec) < 1e-6) cands <- c(cands, cand)
  }
  if (length(cands)) return(round((min(cands) - EPOCH2000) * 1e6))
  round(local_us)
}
utc_to_local_us <- function(us, tz) {
  sec <- EPOCH2000 + us / 1e6
  us + offset_at(sec, tz) * 1e6
}
local_day_of <- function(us, tz) floor_div(utc_to_local_us(us, tz), DAY)

sla_minutes <- function(s, e, ws, we, ls, le, h, m, tz) {
  if (e <= s || ws >= we) return(0)
  if (!(tz %in% names(tzmap))) return(err(sprintf("lanque: unknown timezone '%s'", tz)))
  segs <- segments(ws, we, ls, le); total <- 0
  if (tz %in% names(FIXED)) {
    off <- FIXED[[tz]] * 1e6
    sl <- s + off; el <- e + off
    sd <- floor_div(sl, DAY); ed <- floor_div(el, DAY)
    if (sd == ed) {
      if (is_bd(sd, h, m)) { st <- sl %% DAY; et <- el %% DAY
        for (g in segs) { lo <- max(g[1], st); hi <- min(g[2], et); if (hi > lo) total <- total + hi - lo } }
      return(total / 60000000)
    }
    if (is_bd(sd, h, m)) { st <- sl %% DAY; for (g in segs) { lo <- max(g[1], st); if (g[2] > lo) total <- total + g[2] - lo } }
    if (ed > sd + 1) total <- total + bd_between(sd + 1, ed - 1, h, m) * sum(vapply(segs, function(g) g[2] - g[1], 0))
    if (is_bd(ed, h, m)) { et <- el %% DAY; for (g in segs) { hi <- min(g[2], et); if (hi > g[1]) total <- total + hi - g[1] } }
    return(total / 60000000)
  }
  z <- tzmap[[tz]]
  d <- local_day_of(s, z); last <- local_day_of(e, z)
  while (d <= last) {
    if (is_bd(d, h, m)) for (g in segs) {
      w1 <- local_to_utc_us(d * DAY + g[1], z); w2 <- local_to_utc_us(d * DAY + g[2], z)
      lo <- max(w1, s); hi <- min(w2, e); if (hi > lo) total <- total + hi - lo
    }
    d <- d + 1
  }
  total / 60000000
}
sla_add <- function(s, add, ws, we, ls, le, h, m, tz) {
  if (!is.finite(add) || add < 0) return(err("lanque: add_minutes must be finite and >= 0"))
  if (ws >= we) return(err("lanque: work_start must be before work_end"))
  rem <- floor(add * 60000000 + 0.5)
  if (rem == 0) return(s)
  if (!(tz %in% names(tzmap))) return(err(sprintf("lanque: unknown timezone '%s'", tz)))
  segs <- segments(ws, we, ls, le)
  if (tz %in% names(FIXED)) {
    off <- FIXED[[tz]] * 1e6
    sl <- s + off; cd <- floor_div(sl, DAY); st <- sl %% DAY; first <- TRUE
    repeat {
      if (is_bd(cd, h, m)) for (g in segs) {
        ea <- if (first) max(g[1], st) else g[1]
        if (g[2] > ea) { av <- g[2] - ea; if (rem <= av) return(cd * DAY + ea + rem - off); rem <- rem - av }
      }
      first <- FALSE; cd <- cd + 1
    }
  }
  z <- tzmap[[tz]]
  d <- local_day_of(s, z)
  repeat {
    if (is_bd(d, h, m)) for (g in segs) {
      w1 <- local_to_utc_us(d * DAY + g[1], z); w2 <- local_to_utc_us(d * DAY + g[2], z)
      ef <- max(w1, s)
      if (w2 > ef) { av <- w2 - ef; if (rem <= av) return(ef + rem); rem <- rem - av }
    }
    d <- d + 1
  }
}
is_working <- function(p, ws, we, ls, le, h, m, tz) {
  if (ws >= we) return(FALSE)
  segs <- segments(ws, we, ls, le)
  if (!(tz %in% names(tzmap))) return(err(sprintf("lanque: unknown timezone '%s'", tz)))
  if (tz %in% names(FIXED)) {
    loc <- p + FIXED[[tz]] * 1e6; d <- floor_div(loc, DAY)
    if (!is_bd(d, h, m)) return(FALSE)
    tod <- loc %% DAY
    for (g in segs) if (tod >= g[1] && tod < g[2]) return(TRUE)
    return(FALSE)
  }
  z <- tzmap[[tz]]
  d <- local_day_of(p, z)
  if (!is_bd(d, h, m)) return(FALSE)
  for (g in segs) {
    w1 <- local_to_utc_us(d * DAY + g[1], z); w2 <- local_to_utc_us(d * DAY + g[2], z)
    if (p >= w1 && p < w2) return(TRUE)
  }
  FALSE
}

# Convert SQL constructor syntax (DATE 'x', ARRAY[...]::t[]) into the literal forms the parsers expect.
norm_lit <- function(x) {
  x <- trimws(x)
  x <- gsub("DATE '", "'", x, fixed = TRUE)
  if (grepl("^ARRAY\\[", x)) {
    inner <- sub("^ARRAY\\[", "", x)
    inner <- sub("\\](::[a-z]+\\[\\])?$", "", inner)
    items <- if (nzchar(trimws(inner))) split_top(inner) else character(0)
    items <- vapply(items, function(e) {
      e <- trimws(e)
      e <- sub("::[a-z]+$", "", e)
      if (grepl("^'", e)) e <- substr(e, 2, if (endsWith(e, "'")) nchar(e) - 1 else nchar(e))
      if (grepl('[,{} " ]', e)) paste0('"', e, '"') else e
    }, "", USE.NAMES = FALSE)
    x <- paste0("{", paste(items, collapse = ","), "}")
  }
  x
}
split_named <- function(a) {
  pos <- c(); named <- list()
  for (x in a) {
    mm <- regmatches(x, regexec("^([a-z_]+)\\s*=>\\s*(.*)$", x))[[1]]
    if (length(mm) == 3) named[[mm[2]]] <- norm_lit(mm[3]) else pos <- c(pos, norm_lit(x))
  }
  list(pos = pos, named = named)
}
getarg <- function(sp, name, idx, default) {
  if (!is.null(sp$named[[name]])) return(sp$named[[name]])
  if (length(sp$pos) >= idx) return(sp$pos[idx])
  default
}
sla_params <- function(sp, k) {
  list(ws = parse_time_us(getarg(sp, "work_start", k, "'09:00'")),
       we = parse_time_us(getarg(sp, "work_end", k + 1, "'18:00'")),
       ls = parse_time_us(getarg(sp, "lunch_start", k + 2, "'12:00'")),
       le = parse_time_us(getarg(sp, "lunch_end", k + 3, "'13:00'")),
       h = parse_date_arr(getarg(sp, "holidays", k + 4, "'{}'")),
       m = parse_date_arr(getarg(sp, "makeup_days", k + 5, "'{}'")),
       tz = { t <- getarg(sp, "tz_name", k + 6, "'Asia/Taipei'"); if (is_null(t)) NA else unq(t) })
}
nullarg <- function(i) err(sprintf("argument %d must not be null", i))
null_named <- function(sp, breach_off, tz_idx) {
  nms <- c("work_start", "work_end", "lunch_start", "lunch_end")
  for (q in seq_along(nms)) if (!is.null(sp$named[[nms[q]]]) && is_null(sp$named[[nms[q]]])) return(nullarg(q + breach_off))
  if (!is.null(sp$named$tz_name) && is_null(sp$named$tz_name)) return(nullarg(tz_idx))
  NULL
}

compute <- function(fn, args) {
  sp <- split_named(args); p <- sp$pos
  cal_hm <- function(hi, mi) list(h = parse_date_arr(getarg(sp, "holidays", hi, "'{}'")), m = parse_date_arr(getarg(sp, "makeup_days", mi, "'{}'")))
  if (fn == "lanque_is_business_day") {
    if (is_null(p[1])) return(nullarg(0)); hm <- cal_hm(2, 3)
    return(is_bd(parse_date(p[1]), hm$h, hm$m))
  }
  if (fn == "lanque_add_business_days") {
    if (is_null(p[1])) return(nullarg(0)); if (is_null(p[2])) return(nullarg(1)); hm <- cal_hm(3, 4)
    d <- parse_date(p[1]); n <- parse_int(p[2])
    if (n == 0 || n == I32MIN) return(d)
    step <- if (n > 0) 1 else -1; rem <- abs(n); cur <- d
    while (rem > 0) { cur <- wrap32(cur + step); if (is_bd(cur, hm$h, hm$m)) rem <- rem - 1 }
    return(cur)
  }
  if (fn == "lanque_business_days_between") {
    if (is_null(p[1])) return(nullarg(0)); if (is_null(p[2])) return(nullarg(1)); hm <- cal_hm(3, 4)
    return(bd_between(parse_date(p[1]), parse_date(p[2]), hm$h, hm$m))
  }
  if (fn == "lanque_next_business_day") {
    if (is_null(p[1])) return(nullarg(0)); hm <- cal_hm(2, 3)
    cur <- parse_date(p[1]); while (!is_bd(cur, hm$h, hm$m)) cur <- wrap32(cur + 1); return(cur)
  }
  if (fn == "lanque_month_end_business_day") {
    if (is_null(p[1])) return(nullarg(0)); if (is_null(p[2])) return(nullarg(1)); hm <- cal_hm(3, 4)
    y <- parse_int(p[1]); mo <- parse_int(p[2]); mu <- if (mo < 0) mo + 2^32 else mo
    if (!(mu >= 1 && mu <= 12)) return(err(sprintf("lanque: invalid month %.0f", mu)))
    if (mu == 12) { ny <- y + 1; nm <- 1 } else { ny <- y; nm <- mu + 1 }
    if (ny < -262143 || ny > 262143) return(err(sprintf("lanque: invalid year/month %d/%d", y, mu)))
    cur <- days_since_2000(ny, nm, 1) - 1
    while (!is_bd(cur, hm$h, hm$m)) cur <- cur - 1
    return(cur)
  }
  if (fn == "lanque_business_days_series") {
    if (is_null(p[1])) return(nullarg(0)); if (is_null(p[2])) return(nullarg(1)); hm <- cal_hm(3, 4)
    s <- parse_date(p[1]); e <- parse_date(p[2]); out <- c()
    if (s <= e) for (cur in s:e) if (is_bd(cur, hm$h, hm$m)) out <- c(out, cur)
    return(out)
  }
  if (fn == "lanque_tw_holidays" || fn == "lanque_tw_makeup_days") {
    if (is_null(p[1])) return(nullres())
    y <- parse_int(p[1]); k <- as.character(y)
    lst <- if (fn == "lanque_tw_holidays") HOL[[k]] else MK[[k]]
    if (is.null(lst)) return(numeric(0))
    return(vapply(lst, function(md) as.numeric(as.Date(paste0(y, "-", md))) - as.numeric(D0), 0))
  }
  if (fn %in% c("lanque_sla_minutes", "lanque_sla_breach_minutes")) {
    breach <- fn == "lanque_sla_breach_minutes"
    if (is_null(p[1])) return(nullarg(0)); if (is_null(p[2])) return(nullarg(1))
    if (breach && is_null(p[3])) return(nullarg(2))
    ne <- null_named(sp, if (breach) 2 else 1, if (breach) 9 else 8); if (!is.null(ne)) return(ne)
    q <- sla_params(sp, if (breach) 4 else 3)
    used <- sla_minutes(parse_ts_us(p[1]), parse_ts_us(p[2]), q$ws, q$we, q$ls, q$le, q$h, q$m, q$tz)
    if (is_err(used) || !breach) return(used)
    t <- parse_float(p[3]); d <- used - t
    if (is.nan(d)) return(0)
    return(max(d, 0))
  }
  if (fn == "lanque_sla_add_minutes") {
    if (is_null(p[1])) return(nullarg(0)); if (is_null(p[2])) return(nullarg(1))
    ne <- null_named(sp, 1, 8); if (!is.null(ne)) return(ne)
    q <- sla_params(sp, 3)
    return(sla_add(parse_ts_us(p[1]), parse_float(p[2]), q$ws, q$we, q$ls, q$le, q$h, q$m, q$tz))
  }
  if (fn == "lanque_is_working_time") {
    if (is_null(p[1])) return(nullarg(0))
    ne <- null_named(sp, 0, 7); if (!is.null(ne)) return(ne)
    q <- sla_params(sp, 2)
    return(is_working(parse_ts_us(p[1]), q$ws, q$we, q$ls, q$le, q$h, q$m, q$tz))
  }
  if (fn == "lanque_range_merge") {
    if (is_null(p[1])) return(nullres())
    return(merge_spans(spans_of(parse_range_arr(p[1]))))
  }
  if (fn == "lanque_range_total_seconds") {
    if (is_null(p[1])) return(nullres())
    ms <- merge_spans(spans_of(parse_range_arr(p[1])))
    return(if (length(ms)) sum(vapply(ms, function(s) s[2] - s[1], 0)) / 1e6 else 0)
  }
  if (fn == "lanque_range_subtract") {
    if (is_null(p[1]) || is_null(p[2])) return(nullres())
    return(subtract_spans(span(parse_range(p[1])), spans_of(parse_range_arr(p[2]))))
  }
  if (fn == "lanque_range_gaps") {
    if (is_null(p[1]) || is_null(p[2])) return(nullres())
    return(subtract_spans(span(parse_range(p[2])), spans_of(parse_range_arr(p[1]))))
  }
  if (fn == "lanque_range_overlap_seconds") {
    if (is_null(p[1]) || is_null(p[2])) return(nullres())
    ma <- merge_spans(spans_of(parse_range_arr(p[1]))); mb <- merge_spans(spans_of(parse_range_arr(p[2])))
    i <- 1; j <- 1; tot <- 0
    while (i <= length(ma) && j <= length(mb)) {
      lo <- max(ma[[i]][1], mb[[j]][1]); hi <- min(ma[[i]][2], mb[[j]][2])
      if (hi > lo) tot <- tot + hi - lo
      if (ma[[i]][2] < mb[[j]][2]) i <- i + 1 else j <- j + 1
    }
    return(tot / 1e6)
  }
  stop(paste("unknown fn", fn))
}

# ---------- normalize DB outputs (same rules as oracle_lanque.py) ----------
unesc <- function(s) gsub("\\", "", gsub("\\\\t", "\t", s), fixed = TRUE)
db_norm <- function(kind, st, v, fn) {
  if (st == "ERR") return(list(st = "err", v = v))
  if (st == "NULL" || st == "missing") {
    if (st == "NULL" && kind == "date_i_arr" && fn == "lanque_business_days_series") return(list(st = "ok", v = numeric(0)))
    if (st == "NULL") return(list(st = "null", v = NULL))
    return(list(st = "missing", v = NULL))
  }
  if (kind == "bool") return(list(st = "ok", v = v %in% c("t", "true")))
  if (kind %in% c("int", "float")) return(list(st = "ok", v = as.numeric(v)))
  if (kind == "date_i") return(list(st = "ok", v = parse_date(v)))
  if (kind == "date_i_arr") { a <- parse_date_arr(v); return(list(st = "ok", v = a)) }
  if (kind == "ts_us") return(list(st = "ok", v = ts_text_to_us(v)))
  if (kind == "ranges") {
    a <- parse_range_arr(v)
    return(list(st = "ok", v = lapply(a, span)))
  }
  stop(kind)
}
py_parse <- function(ref, kind) {
  # python repr: ('ok', True) | ('err', 'msg') | ('null', None) | ('ok', [..]) | ('ok', 1.5)
  m <- regmatches(ref, regexec("^\\('([a-z]+)', (.*)\\)$", ref))[[1]]
  st <- m[2]; val <- m[3]
  if (st == "err") { v <- val; if (startsWith(v, "'") || startsWith(v, '"')) v <- substring(v, 2, nchar(v) - 1); return(list(st = "err", v = gsub("''", "'", v))) }
  if (st == "null") return(list(st = "null", v = NULL))
  if (val == "True") return(list(st = "ok", v = TRUE))
  if (val == "False") return(list(st = "ok", v = FALSE))
  if (startsWith(val, "[")) {
    inner <- substring(val, 2, nchar(val) - 1)
    if (!nzchar(trimws(inner))) return(list(st = "ok", v = if (kind == "ranges") list() else numeric(0)))
    items <- split_top(inner)
    if (kind == "ranges") {
      return(list(st = "ok", v = lapply(items, function(x) { x <- trimws(x); if (x == "None") return(NULL); p <- as.numeric(strsplit(gsub("[()]", "", x), ",")[[1]]); c(p[1], p[2]) })))
    }
    return(list(st = "ok", v = as.numeric(trimws(items))))
  }
  list(st = "ok", v = as.numeric(val))
}
cmp <- function(a, b, kind) {
  if (a$st != b$st) return(c(FALSE, NA))
  if (a$st != "ok") { if (a$st == "err") return(c(identical(a$v, b$v), NA)); return(c(TRUE, NA)) }
  if (kind == "ranges") {
    if (length(a$v) != length(b$v)) return(c(FALSE, NA))
    if (length(a$v) == 0) return(c(TRUE, NA))
    ok <- all(vapply(seq_along(a$v), function(i) isTRUE(all.equal(a$v[[i]], b$v[[i]])), TRUE))
    return(c(ok, NA))
  }
  if (length(a$v) != length(b$v)) return(c(FALSE, NA))
  if (length(a$v) == 0) return(c(TRUE, NA))
  if (kind %in% c("float", "ts_us")) {
    d <- abs(a$v - b$v); d[is.na(d)] <- 0
    same <- (a$v == b$v) | (is.infinite(a$v) & is.infinite(b$v) & sign(a$v) == sign(b$v))
    return(c(all(same), max(d)))
  }
  c(all(a$v == b$v), NA)
}

fns <- unique(inp[["function"]])
res <- data.frame()
fails <- c("i\tfunction\tkey\tr_value\tpython_ref\trust\tportable\tnote")
agg <- list()
for (k in seq_len(nrow(inp))) {
  fn <- inp$function.[k]; kind <- inp$kind[k]
  a <- strsplit(inp$args[k], "\037", fixed = TRUE)[[1]]
  rv <- tryCatch(compute(fn, a), error = function(e) err(paste("R error:", conditionMessage(e))))
  r <- if (is_err(rv)) list(st = "err", v = rv$msg) else if (inherits(rv, "lanque_null")) list(st = "null", v = NULL) else list(st = "ok", v = rv)
  py <- py_parse(inp$python_ref[k], kind)
  ru <- db_norm(kind, inp$rust_status[k], unesc(inp$rust_value[k]), fn)
  po <- db_norm(kind, inp$portable_status[k], unesc(inp$portable_value[k]), fn)
  c1 <- cmp(r, py, kind); c2 <- cmp(r, ru, kind); c3 <- cmp(r, po, kind)
  if (is.null(agg[[fn]])) agg[[fn]] <- c(cases = 0, r_py = 0, r_rust = 0, r_port = 0, max_r_port = 0)
  agg[[fn]]["cases"] <- agg[[fn]]["cases"] + 1
  agg[[fn]]["r_py"] <- agg[[fn]]["r_py"] + c1[1]
  agg[[fn]]["r_rust"] <- agg[[fn]]["r_rust"] + c2[1]
  agg[[fn]]["r_port"] <- agg[[fn]]["r_port"] + c3[1]
  if (!is.na(c3[2]) && c3[2] > agg[[fn]]["max_r_port"]) agg[[fn]]["max_r_port"] <- c3[2]
  if (!(c1[1] && c2[1] && c3[1])) {
    fails <- c(fails, paste(inp$i[k], fn, inp$key[k], paste(r$st, paste(unlist(r$v), collapse = ",")), inp$python_ref[k],
                            paste(inp$rust_status[k], inp$rust_value[k]), paste(inp$portable_status[k], inp$portable_value[k]),
                            paste(c1[1], c2[1], c3[1]), sep = "\t"))
  }
}
out <- file(file.path(rd, sprintf("r_oracle_%s_summary.tsv", tag)), "w")
writeLines("function\tcases\tr_vs_python_pass\tr_vs_rust_pass\tr_vs_portable_pass\tmax_abs_err_r_portable", out)
tot <- c(0, 0, 0, 0)
for (fn in names(agg)) {
  a <- agg[[fn]]
  writeLines(paste(fn, a["cases"], a["r_py"], a["r_rust"], a["r_port"], a["max_r_port"], sep = "\t"), out)
  tot <- tot + c(a["cases"], a["r_py"], a["r_rust"], a["r_port"])
}
writeLines(paste("TOTAL", tot[1], tot[2], tot[3], tot[4], "", sep = "\t"), out)
close(out)
writeLines(fails, file.path(rd, sprintf("r_oracle_%s_failures.tsv", tag)))
cat(readLines(file.path(rd, sprintf("r_oracle_%s_summary.tsv", tag))), sep = "\n")
cat("failures:", length(fails) - 1, "\n")
