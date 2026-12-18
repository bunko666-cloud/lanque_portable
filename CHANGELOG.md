# Changelog

## 0.1.1 — 2026-12-18

- 與 Rust 版 lanque 0.1.1 同步：純量 `date` / `timestamptz` 參數為 `infinity` / `-infinity`，或 `holidays` / `makeup_days`
  陣列含無限日期時，回報 SQLSTATE `22008`，訊息如 `lanque_next_business_day: infinite date is not supported (argument "d")`。
- 新增 4 個內部輔助函式（`lanque_portable_reject_inf_*`）。
- 區間函式的 `tstzrange` 無界端點維持支援。
- 新增升級腳本 `lanque_portable--0.1.0--0.1.1.sql`，已在檔案系統 `CREATE EXTENSION` 與 pg_tle 1.5.3 測試 `ALTER EXTENSION ... UPDATE TO '0.1.1'`。
- 新增回歸案例 `tests/09_regression_infinite_inputs.sql`。

## 0.1.0

- 首次發布。
