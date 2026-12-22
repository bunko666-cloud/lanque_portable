<p align="center">
  <img src="assets/lanque-logo.png" alt="lanque（台灣藍鵲）logo" width="200" />
</p>

[![PostgreSQL 14-19 tests](https://github.com/bunko666-cloud/lanque_portable/actions/workflows/test.yml/badge.svg)](https://github.com/bunko666-cloud/lanque_portable/actions/workflows/test.yml)

# lanque_portable 0.2.0 — 台灣藍鵲（lanque）的純 SQL / PL/pgSQL 可攜版

> **English summary.** `lanque_portable` is a pure SQL / PL/pgSQL re-implementation of the
> [lanque](https://github.com/bunko666-cloud/lanque) extension (Rust/pgrx): Taiwan business calendar
> (weekends, 2024–2027 national holidays and Saturday makeup workdays), SLA working minutes with lunch
> breaks and time zones, and `tstzrange[]` set algebra. It targets managed PostgreSQL services such as
> Amazon RDS and GCP Cloud SQL, where user-compiled Rust extensions cannot be installed and PL/Python /
> PL/R are not offered. All 18 public functions keep exactly the same names, signatures, defaults, return
> types, IMMUTABLE and PARALLEL SAFE labels and STRICT/non-STRICT behaviour as the Rust version.
> It can be installed three ways: a plain `.sql` script that creates a `lanque_portable` schema,
> `CREATE EXTENSION` from the filesystem, or `pg_tle`. Verified on PostgreSQL 19.0 (Debian GNU/Linux 13,
> x86_64): a 20,314-case test set gives 20314/20314 matches for Python reference vs Rust, Python reference
> vs portable, Rust vs portable and Base R vs portable, in all three install modes (max_abs_err = 0).
> Since 0.1.1 both editions reject infinite `date`/`timestamptz` inputs with the same error (see below).
> Functional verification only — no performance testing was done. License: Apache License 2.0. Supported PostgreSQL versions: 14–19 (tested).

lanque（Rust/pgrx 0.19.5 擴充，[github.com/bunko666-cloud/lanque](https://github.com/bunko666-cloud/lanque)，commit `0ac7873`）提供台灣營業日曆、SLA 工時與 `tstzrange[]` 集合運算函式 `lanque_*`。
在 Amazon RDS、GCP Cloud SQL 等託管服務上無法安裝自行編譯的 Rust 擴充，而且這些服務也沒有提供 PL/Python、PL/R。
`lanque_portable` 只用 LANGUAGE sql 與 plpgsql 重新實作同一組 API，函式名稱、參數名稱與型別、預設值、回傳型別、
IMMUTABLE / STRICT / PARALLEL SAFE 都與 Rust 版相同，因此可以直接在託管服務上用 psql 安裝。

## 內容

| 檔案 | 用途 |
|---|---|
| `lanque_portable--0.1.0.sql` | 擴充腳本（使用 `@extschema@`），搭配 control 檔放到伺服器的 extension 目錄 |
| `lanque_portable.control` | `relocatable = false`（原因見下） |
| `install_plain.sql` | 不需要伺服器檔案系統權限：建立 schema `lanque_portable` 並在其中建立函式（不註冊為 extension） |
| `pgtle_install_lanque_portable.sql` | 以 `pgtle.install_extension('lanque_portable','0.1.0',...)` 註冊，之後 `CREATE EXTENSION lanque_portable` |
| `uninstall_plain.sql` | `DROP SCHEMA lanque_portable CASCADE` |
| `uninstall_extension.sql` | `DROP EXTENSION lanque_portable`，並附上 pg_tle 的 `pgtle.uninstall_extension` |
| `tests/` | Python 參考實作、Base R 參考、彙整報表、語意探針 SQL、時區名稱對照表 |
| `results/` | 三種安裝方式的逐函式比較表，以及內建假日資料逐年比對 |

## 三種安裝方式

所有 psql 都建議加 `-X`。

1. **一般 SQL 腳本**（只要有在資料庫建立 schema 的權限即可，最適合沒有 pg_tle 的託管服務）：
   ```bash
   psql -X -d DB -f install_plain.sql
   ```
   之後用 `lanque_portable.lanque_add_business_days(...)` 或 `SET search_path = lanque_portable, public;`。
   解除安裝：`psql -X -d DB -f uninstall_plain.sql`。
2. **檔案系統 `CREATE EXTENSION`**（自行管理的伺服器）：把 control 與 SQL 複製到 `pg_config --sharedir`/extension/，
   ```sql
   CREATE SCHEMA lp;
   CREATE EXTENSION lanque_portable SCHEMA lp;
   ```
3. **pg_tle**（Amazon RDS 等有提供 pg_tle 的服務）：需要 `shared_preload_libraries` 含 pg_tle，並具有 `pgtle_admin` 角色。
   ```bash
   psql -X -d DB -f pgtle_install_lanque_portable.sql
   ```
   再執行 `CREATE EXTENSION lanque_portable;`。

注意：

- Rust 版 `lanque` 與 `lanque_portable` 的公開函式同名，**不能安裝在同一個 schema**。要並存時，請把可攜版裝到另一個 schema（例如 `lp`）。
- pg_tle 註冊的擴充名稱不能和 extension 目錄中已存在的 `.control` 同名，否則 `pgtle.install_extension` 會回報 `control file already exists for the "lanque_portable" extension`。也就是說，同一台伺服器不能同時安裝「檔案系統版」和「pg_tle 版」的 `lanque_portable`。

### 從 0.1.1 升級到 0.1.2

- 檔案系統 `CREATE EXTENSION`：把 0.1.2 的 control 與 SQL（含 `lanque_portable--0.1.1--0.1.2.sql`）複製到 extension 目錄，再執行
  `ALTER EXTENSION lanque_portable UPDATE TO '0.1.2';`
- pg_tle：先註冊 0.1.2 與升級路徑，再升級：
  ```sql
  -- 先執行 pgtle_install_lanque_portable.sql（註冊 0.1.2）
  SELECT pgtle.install_update_path('lanque_portable', '0.1.1', '0.1.2', $_$ ... lanque_portable--0.1.1--0.1.2.sql 的內容 ... $_$);
  ALTER EXTENSION lanque_portable UPDATE TO '0.1.2';
  ```
- 一般 SQL 腳本（plain）：在 schema `lanque_portable` 中執行 `lanque_portable--0.1.1--0.1.2.sql`，並把其中的 `@extschema@` 換成 `lanque_portable`；
  或先解除安裝再執行 0.1.2 的 `install_plain.sql`。

### 從 0.1.0 升級到 0.1.1

- 檔案系統 `CREATE EXTENSION`：把 0.1.1 的 control 與 SQL（含 `lanque_portable--0.1.0--0.1.1.sql`）複製到 extension 目錄，再執行
  `ALTER EXTENSION lanque_portable UPDATE TO '0.1.1';`
- pg_tle：先註冊升級路徑，再升級：
  ```sql
  SELECT pgtle.install_update_path('lanque_portable', '0.1.0', '0.1.1', $_$ ... lanque_portable--0.1.0--0.1.1.sql 的內容 ... $_$);
  ALTER EXTENSION lanque_portable UPDATE TO '0.1.1';
  ```
- 一般 SQL 腳本（plain）：在 schema `lanque_portable` 中執行 `lanque_portable--0.1.0--0.1.1.sql`，並把其中的 `@extschema@` 換成 `lanque_portable`；
  或先解除安裝再執行 0.1.1 的 `install_plain.sql`。

### 為什麼 relocatable = false

PostgreSQL 只在 **非 relocatable** 的擴充中把 `@extschema@` 換成目標 schema；relocatable 擴充不會替換。
本腳本以 `@extschema@.` 限定內部輔助函式與時區對照表，所以必須 `relocatable = false`。安裝時可用 `SCHEMA` 指定 schema；若該 schema 不存在要先建立。
pg_tle 一律把擴充寫成 `relocatable = false`，所以 pg_tle 路徑也會正確替換。

## 函式清單（18 個，與 Rust 版同名同簽章）

| 函式 | 回傳 | STRICT | 語言 |
|---|---|---|---|
| `lanque_is_business_day(d date, holidays date[] DEFAULT '{}', makeup_days date[] DEFAULT '{}')` | boolean | 否 | plpgsql |
| `lanque_add_business_days(d date, n integer, holidays date[] DEFAULT '{}', makeup_days date[] DEFAULT '{}')` | date | 否 | plpgsql |
| `lanque_business_days_between(start_d date, end_d date, holidays date[] DEFAULT '{}', makeup_days date[] DEFAULT '{}')` | integer | 否 | plpgsql |
| `lanque_next_business_day(d date, holidays date[] DEFAULT '{}', makeup_days date[] DEFAULT '{}')` | date | 否 | plpgsql |
| `lanque_month_end_business_day(year integer, month integer, holidays date[] DEFAULT '{}', makeup_days date[] DEFAULT '{}')` | date | 否 | plpgsql |
| `lanque_business_days_series(start_d date, end_d date, holidays date[] DEFAULT '{}', makeup_days date[] DEFAULT '{}')` | SETOF date | 否 | plpgsql |
| `lanque_tw_holidays(year integer)` | date[] | 是 | sql |
| `lanque_tw_makeup_days(year integer)` | date[] | 是 | sql |
| `lanque_sla_minutes(start_ts timestamptz, end_ts timestamptz, work_start time DEFAULT '09:00', work_end time DEFAULT '18:00', lunch_start time DEFAULT '12:00', lunch_end time DEFAULT '13:00', holidays date[] DEFAULT '{}', makeup_days date[] DEFAULT '{}', tz_name text DEFAULT 'Asia/Taipei')` | double precision | 否 | sql |
| `lanque_sla_add_minutes(start_ts timestamptz, add_minutes double precision, ...同上預設...)` | timestamptz | 否 | sql |
| `lanque_is_working_time(ts timestamptz, ...同上預設...)` | boolean | 否 | sql |
| `lanque_sla_breach_minutes(start_ts timestamptz, end_ts timestamptz, target_minutes double precision, ...同上預設...)` | double precision | 否 | plpgsql |
| `lanque_range_merge(ranges_in tstzrange[])` | tstzrange[] | 是 | sql |
| `lanque_range_subtract(base tstzrange, cuts tstzrange[])` | tstzrange[] | 是 | sql |
| `lanque_range_gaps(ranges_in tstzrange[], bounds tstzrange)` | tstzrange[] | 是 | sql |
| `lanque_range_total_seconds(ranges_in tstzrange[])` | double precision | 是 | sql |
| `lanque_rrule_expand(dtstart date, rrule text, window_end date DEFAULT NULL, max_results integer DEFAULT 1000)` | date[] | 否 | plpgsql |
| `lanque_range_overlap_seconds(a tstzrange[], b tstzrange[])` | double precision | 是 | sql |

全部為 IMMUTABLE、PARALLEL SAFE，與 Rust 版相同。內部輔助函式 28 個，名稱以 `lanque_portable_` 開頭；另有時區對照表 `lanque_portable_tz`。

## 相容性

| 項目 | 結果 |
|---|---|
| 公開函式數 | 18，與 Rust 版一致 |
| 簽章、預設值、回傳型別、IMMUTABLE / STRICT / PARALLEL | 逐一比對一致（plain 與檔案系統安裝皆比對） |
| 內建假日資料 | 逐年比對 -5000..5000 共 10001 個年份，假日與補班日全部相同 |
| PostgreSQL | 支援 14–19（已測試）：14.25、15.20、16.16、17.12、18.7、19.0，三種安裝方式（plain、檔案系統 CREATE EXTENSION、pg_tle 1.5.3）的 Python 參考對照全部通過；GitHub Actions 對 PG 14–19 持續測試。 / Supported PostgreSQL versions: 14–19 (tested) |
| pg_tle | 1.5.3（官方支援 PG 12–19），在 PG 19.0 正式版編譯、安裝、註冊成功 |

## 驗證

- 測試環境：Debian GNU/Linux 13 (trixie)、x86_64、PostgreSQL 19.0 (Debian 19.0-2.pgdg13+1)。
- `tests/09_regression_infinite_inputs.sql`：0.1.1 無限輸入回歸案例（每個無限輸入都應回報 22008）。
- `tests/oracle_lanque.py`：純 Python 參考實作，對照 Rust lanque 與 portable，共 20,314 個案例。涵蓋週末、農曆年假與補班日、上下班時間外開始或結束、下班早於上班、同一時刻、NULL、NULL 陣列元素、空／重疊／相鄰區間、區間邊界開閉、無界區間、Asia/Taipei 與其他時區（含日光節約時間的空檔與重複時段、別名）、session TimeZone 切換、跨年、BC 與極端年份、負月份、NaN/±Infinity 等。
- `tests/r_oracle_lanque.R`：Base R 4.5.0 參考實作（不需額外套件），讀取 `tests/export_cases_for_r.py` 匯出的案例。
- `tests/compare_report.py`：把兩份摘要合併成逐函式比較表。
- 每個 SQL 測試都先設定 `SET statement_timeout` 與 `SET temp_file_limit`。

結果（三種安裝方式：plain schema、pg_tle、檔案系統 CREATE EXTENSION；三份逐函式比較表完全相同）：

| 函式 | 案例 | Python vs Rust | Python vs portable | Rust vs portable | Base R vs portable |
|---|---|---|---|---|---|
| `lanque_is_business_day` | 606 | 606 | 606 | 606 | 606 |
| `lanque_add_business_days` | 3194 | 3194 | 3194 | 3194 | 3194 |
| `lanque_business_days_between` | 5446 | 5446 | 5446 | 5446 | 5446 |
| `lanque_next_business_day` | 551 | 551 | 551 | 551 | 551 |
| `lanque_month_end_business_day` | 233 | 233 | 233 | 233 | 233 |
| `lanque_business_days_series` | 71 | 71 | 71 | 71 | 71 |
| `lanque_tw_holidays` | 17 | 17 | 17 | 17 | 17 |
| `lanque_tw_makeup_days` | 17 | 17 | 17 | 17 | 17 |
| `lanque_sla_minutes` | 3279 | 3279 | 3279 | 3279 | 3279 |
| `lanque_sla_add_minutes` | 3851 | 3851 | 3851 | 3851 | 3851 |
| `lanque_is_working_time` | 1391 | 1391 | 1391 | 1391 | 1391 |
| `lanque_sla_breach_minutes` | 406 | 406 | 406 | 406 | 406 |
| `lanque_range_merge` | 58 | 58 | 58 | 58 | 58 |
| `lanque_range_subtract` | 160 | 160 | 160 | 160 | 160 |
| `lanque_range_gaps` | 159 | 159 | 159 | 159 | 159 |
| `lanque_range_total_seconds` | 58 | 58 | 58 | 58 | 58 |
| `lanque_range_overlap_seconds` | 817 | 817 | 817 | 817 | 817 |
| **合計** | **20314** | **20314** | **20314** | **20314** | **20314** |

所有比較的 max_abs_err 都是 0。

## 0.1.1 變更：無限日期／時間戳輸入

0.1.0 時，`infinity` / `-infinity` 這類極端輸入在 Rust 版與可攜版的行為不一致（20,314 個 oracle 案例不含這些輸入）：

- `lanque_is_business_day('infinity')`：Rust `true`，portable `false`。
- `lanque_next_business_day('infinity')`：Rust `infinity`，portable `-infinity`。
- `lanque_business_days_between('-infinity', '2026-01-01')`：Rust `-1533910105`，portable `1533923676`。
- `lanque_add_business_days('infinity', -1)`、`('-infinity', 1)`、`('-infinity', -1)`：Rust 回傳日期，portable 回報 `date out of range`。
- `lanque_sla_minutes('2026-01-05', 'infinity')`：portable 回報 `bigint out of range`。
- `lanque_business_days_series` 以 `infinity` 為上界時，可能耗盡記憶體。

**0.1.1 的統一規則（Rust 版 lanque 0.1.1 與 lanque_portable 0.1.1 相同）**：

- 純量 `date` / `timestamptz` 參數為 `infinity` 或 `-infinity` 時，一律回報錯誤，SQLSTATE `22008`，
  訊息格式為 `lanque_<函式>: infinite date is not supported (argument "<參數>")`（時間戳為 `infinite timestamp`）。
- `holidays` / `makeup_days` 陣列中含有無限日期時，同樣回報錯誤（argument 為 `"holidays"` 或 `"makeup_days"`）。
- 適用函式：`lanque_is_business_day`、`lanque_add_business_days`、`lanque_business_days_between`、`lanque_next_business_day`、
  `lanque_month_end_business_day`（只有假日陣列）、`lanque_business_days_series`、`lanque_sla_minutes`、`lanque_sla_add_minutes`、
  `lanque_is_working_time`、`lanque_sla_breach_minutes`。`lanque_tw_holidays` / `lanque_tw_makeup_days` 只接受整數年份，不受影響。
- 五個區間函式（`lanque_range_merge`、`lanque_range_subtract`、`lanque_range_gaps`、`lanque_range_total_seconds`、
  `lanque_range_overlap_seconds`）的 `tstzrange` **無界端點仍然支援**，因為區間中的「無限」代表「沒有邊界」，集合運算有明確定義。
- 理由：無限的日期沒有星期幾，也沒有營業日數，任何數值結果都是任意的；明確報錯比回傳錯誤結果或耗盡記憶體安全。

仍存在的差異：

1. **PL/pgSQL 錯誤多了 CONTEXT 行**：錯誤訊息本身與 SQLSTATE 相同，PL/pgSQL 會另外附上呼叫堆疊。
2. **效能**：未做任何效能測試，也不宣稱速度。

## 相關連結

- 原版 Rust 擴充：[github.com/bunko666-cloud/lanque](https://github.com/bunko666-cloud/lanque)
- 台灣藍鵲系列文章：
  - [台灣藍鵲（lanque）× PG 19 實戰（一）：總覽與五分鐘上手](https://bunko666-cloud.github.io/posts/lanque01-pg19-business-calendar-sla-overview/)
  - [台灣藍鵲（lanque）× PG 19 實戰（二）：台灣連假、週六補班日與營業日曆設計](https://bunko666-cloud.github.io/posts/lanque02-pg19-tw-business-calendar/)
  - [台灣藍鵲（lanque）× PG 19 實戰（三）：SLA 工作分鐘數、午休扣除與跨時區到期時間](https://bunko666-cloud.github.io/posts/lanque03-pg19-sla-working-minutes/)
  - [台灣藍鵲（lanque）× PG 19 實戰（四）：tstzrange[] 掃描線集合代數](https://bunko666-cloud.github.io/posts/lanque04-pg19-tstzrange-set-algebra/)

## 作者

見 [CONTRIBUTORS.md](CONTRIBUTORS.md)。授權：Apache License 2.0（見 [LICENSE](LICENSE)），與 lanque 相同。

## 0.1.2 變更：NULL 參數的錯誤

從 0.1.2 起，不允許為 NULL 的參數若傳入 NULL，會回報 SQLSTATE `22004`（`null_value_not_allowed`），
訊息格式為 `<函式名稱>: argument "<參數名稱>" must not be NULL`，與 Rust 版 lanque 0.1.2 完全相同。

```sql
SELECT lanque_is_business_day(NULL);
-- ERROR:  lanque_is_business_day: argument "d" must not be NULL
```

0.1.1 的錯誤是 `P0001: argument N must not be null`（Rust 版則是 `XX000`）。
NULL 的 `holidays` / `makeup_days` 仍視為空陣列；STRICT 函式傳 NULL 仍回傳 NULL。
回歸案例：`tests/regression_null_arguments.sql`。
