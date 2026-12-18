#!/usr/bin/env bash
# Functional check for lanque_portable on one PostgreSQL major version (used by GitHub Actions and locally).
# Installs the extension three ways (plain install_plain.sql, filesystem CREATE EXTENSION, pg_tle) and
# compares each installation with the pure-Python reference in tests/oracle_lanque.py.
# Needs neither R nor the Rust extension. Functional check only (no timing).
#
# Environment:
#   PG       PostgreSQL major version (required), e.g. 16; binaries are taken from /usr/lib/postgresql/$PG/bin
#   PGPORT   port for the temporary cluster (default 55432)
#   WORKDIR  directory for the temporary cluster and socket (default: a new directory under TMPDIR)
# Usage: PG=16 tests/ci_check.sh [OUTDIR]
set -euo pipefail
NAME=lanque
EXPECT=20314
: "${PG:?set PG to the PostgreSQL major version}"
PG=$PG
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT=${1:-ci-results}
mkdir -p "$OUT"
BIN=/usr/lib/postgresql/$PG/bin
EXTDIR=$("$BIN/pg_config" --sharedir)/extension
PORT=${PGPORT:-55432}
WORK=${WORKDIR:-$(mktemp -d)}
mkdir -p "$WORK"
DATA="$WORK/pgdata_$PG"
RUNUSER=$(id -un)
SUDO=""; [ "$(id -u)" -eq 0 ] || SUDO="sudo"

cleanup() { "$BIN/pg_ctl" -D "$DATA" stop -m fast >/dev/null 2>&1 || true; }
trap cleanup EXIT

"$BIN/initdb" -D "$DATA" -E UTF8 --locale=C.UTF-8 --auth=trust > "$OUT/initdb.log" 2>&1
"$BIN/pg_ctl" -D "$DATA" -l "$OUT/postgres.log" -w \
  -o "-p $PORT -k $WORK -c listen_addresses='' -c shared_preload_libraries=pg_tle" start >/dev/null
PSQL="$BIN/psql -X -q -h $WORK -p $PORT"
$PSQL -d postgres -Atc "SELECT version()"
$PSQL -d postgres -Atc "SELECT 1 FROM pg_roles WHERE rolname = '$RUNUSER'" | grep -q 1 || \
  $PSQL -d postgres -c "CREATE ROLE \"$RUNUSER\" SUPERUSER LOGIN"

$SUDO cp "$ROOT/lanque_portable.control" "$ROOT"/lanque_portable--*.sql "$EXTDIR/"

fail=0
printf "pg\tmode\tinstall\tcases\tpy_vs_portable_pass\tresult\n" > "$OUT/ci_summary.tsv"
for m in plain fs tle; do
  db="ci_$m"
  $PSQL -d postgres -c "DROP DATABASE IF EXISTS $db" -c "CREATE DATABASE $db" > /dev/null
  L="$OUT/install_$m.log"
  irc=0
  case $m in
    plain) $PSQL -d $db -v ON_ERROR_STOP=1 -f "$ROOT/install_plain.sql" > "$L" 2>&1 || irc=$? ;;
    fs) $PSQL -d $db -v ON_ERROR_STOP=1 -c "CREATE SCHEMA lanque_portable" \
          -c "CREATE EXTENSION lanque_portable SCHEMA lanque_portable" > "$L" 2>&1 || irc=$? ;;
    tle) $SUDO mv "$EXTDIR/lanque_portable.control" "$WORK/lanque_portable.control.saved"
         { $PSQL -d $db -v ON_ERROR_STOP=1 -c "CREATE EXTENSION pg_tle" \
             -f "$ROOT/pgtle_install_lanque_portable.sql" -c "CREATE SCHEMA lanque_portable" \
             -c "CREATE EXTENSION lanque_portable SCHEMA lanque_portable"; } > "$L" 2>&1 || irc=$?
         $SUDO mv "$WORK/lanque_portable.control.saved" "$EXTDIR/lanque_portable.control" ;;
  esac
  tag="lanque_${m}"
  python3 "$ROOT/tests/oracle_lanque.py" --psql "$BIN/psql" --host "$WORK" --port "$PORT" --db "$db" \
    --rust-schema none --port-schema lanque_portable --outdir "$OUT" --tag "$tag" > "$OUT/oracle_$tag.log" 2>&1 || true
  read -r c p <<< "$(awk -F'\t' '$1=="TOTAL"{print $2,$4}' "$OUT/oracle_${tag}_summary.tsv")"
  f=$(awk -F'\t' 'NR>1 && $1=="py_vs_portable"' "$OUT/oracle_${tag}_failures.tsv" | wc -l)
  inst=ok; [ "$irc" -eq 0 ] || inst="FAIL(rc=$irc)"
  res=PASS
  if [ "$irc" -ne 0 ] || [ "$c" != "$EXPECT" ] || [ "$p" != "$EXPECT" ] || [ "$f" -ne 0 ]; then res=FAIL; fail=1; fi
  reg=""
  # regression scripts: every "-- expects ..." comment must match the outcome of the next statement
  for t in 09_regression_infinite_inputs regression_null_arguments; do
    PGOPTIONS="-c search_path=lanque_portable,public -c timezone=Asia/Taipei" $PSQL -d $db -v ON_ERROR_STOP=0 \
      -f "$ROOT/tests/$t.sql" > "$OUT/regression_${t}_$m.out" 2>&1 || true
    python3 "$ROOT/tests/check_regression.py" "$ROOT/tests/$t.sql" "$OUT/regression_${t}_$m.out" \
      > "$OUT/regression_${t}_$m.check" 2>&1 || { res=FAIL; fail=1; }
    reg="$reg $t:$(tail -n1 "$OUT/regression_${t}_$m.check" | sed 's/statements with expectation: //; s/, mismatches: /\//')"
  done
  printf "%s\t%s\t%s\t%s\t%s\t%s%s\n" "$PG" "$m" "$inst" "$c" "$p" "$res" "	regression (matched/checked)" >> "$OUT/ci_summary.tsv"
  echo "PG $PG mode $m: install=$inst py_vs_portable=$p/$c failures=$f -> $res${reg:+; regression$reg}"
done
cat "$OUT/ci_summary.tsv"
exit $fail
