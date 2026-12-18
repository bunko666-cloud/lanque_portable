# Changelog

## 0.1.2 — 2026-12-18

- 與 Rust 版 lanque 0.1.2 同步：不允許為 NULL 的參數若傳入 NULL，回報 SQLSTATE `22004`（`null_value_not_allowed`），
  訊息為 `<function_name>: argument "<param>" must not be NULL`，例如 `lanque_sla_breach_minutes: argument "start_ts" must not be NULL`。
- 0.1.1 以前這類錯誤是 SQLSTATE `P0001`、訊息 `argument N must not be null`（以參數位置編號）；
  `lanque_sla_breach_minutes` 的部分參數還會沿用內部 `lanque_sla_minutes` 的編號。
- NULL 檢查改在 ±infinity 檢查之前執行（與 Rust 版相同）。只有同時傳入 NULL 與無限值時，回報的錯誤才可能與 0.1.1 不同。
- NULL 的 `holidays` / `makeup_days` 仍視為空陣列；STRICT 函式（`lanque_tw_holidays`、`lanque_tw_makeup_days`、區間函式）傳 NULL 仍回傳 NULL。
- 內部輔助函式 `lanque_portable_null_arg(int)` 改為 `lanque_portable_null_arg(text, text)`。公開函式簽章不變。
- 新增升級腳本 `lanque_portable--0.1.1--0.1.2.sql`，已在檔案系統 `CREATE EXTENSION` 與 pg_tle 1.5.3 測試 `ALTER EXTENSION ... UPDATE TO '0.1.2'`。
- 新增回歸案例 `tests/regression_null_arguments.sql`。`tests/oracle_lanque.py` 的 NULL 參考訊息改為新格式。

## 0.1.1 — 2026-12-18

- 與 Rust 版 lanque 0.1.1 同步：純量 `date` / `timestamptz` 參數為 `infinity` / `-infinity`，或 `holidays` / `makeup_days`
  陣列含無限日期時，回報 SQLSTATE `22008`，訊息如 `lanque_next_business_day: infinite date is not supported (argument "d")`。
- 新增 4 個內部輔助函式（`lanque_portable_reject_inf_*`）。
- 區間函式的 `tstzrange` 無界端點維持支援。
- 新增升級腳本 `lanque_portable--0.1.0--0.1.1.sql`，已在檔案系統 `CREATE EXTENSION` 與 pg_tle 1.5.3 測試 `ALTER EXTENSION ... UPDATE TO '0.1.1'`。
- 新增回歸案例 `tests/09_regression_infinite_inputs.sql`。

## 0.1.0

- 首次發布。
