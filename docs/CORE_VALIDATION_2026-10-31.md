# Python 3.15.2 core-environment validation — 2026-10-31

Additive record for the `.venv3152` core environment. Does not replace or regenerate existing reports, manifests, PDFs or v2.2.1 artifacts. No dependency, staging, commit or push operation was performed while writing this file.

Target interpreter: `.venv3152/bin/python` (Python 3.15.2) — deliberately not the repository default `.venv/bin/python` (Python 3.15.0), because the subject of this validation is the 3.15.2 core set.

## Provenance

Historical probe output was produced by the user in an interactive shell on 2026-10-31 (19:03–19:30 EDT) and read from the terminal transcript. The historical probes were not re-executed for this record. The maintenance pass separately compared both installed inventories against their pins using importlib.metadata; current checks are described below.

## Results

| Evidence | Result | Verification level |
|---|---|---|
| numpy → pandas → Arrow → DuckDB → Polars interoperability | PASS, exit 0 | User-executed; output read from transcript |
| dtype and null semantics (pandas/Arrow stage) | Completed | User-executed; probe aborted later, at the DuckDB stage |
| DuckDB type mapping and null-aware aggregates | PASS | User-executed |
| DuckDB tz-aware retrieval, before `pytz` | FAIL — `InvalidInputException: Required module 'pytz' failed to import` | User-executed |
| Timezone round trip, after `pytz==2026.5` | PASS, exit 0 | User-executed |
| `uv pip check` | 31 packages, all compatible | User-executed |
| Historical Git working tree | Clean, `main...origin/main` | User-executed; current maintenance tree contains the report and current core specification |

Runtime: Python 3.15.2, NumPy 2.5.4, Pandas 3.1.0, PyArrow 26.0.0, DuckDB 2.0.0, Polars 1.41.2, pytz 2026.5. Scope is single-process, in-memory, small two-to-five-row tests — not cluster, volume or performance validation.

## Behavioral findings — Pandas 3 / Arrow 26

| Column | Pandas dtype | Arrow type | DuckDB type |
|---|---|---|---|
| `s` (text, one None) | `str` | `large_string` | `VARCHAR` |
| `ni` (nullable int, one None) | `Int64` | `int64` | `BIGINT` |
| `f` (float, one NaN) | `float64` | `double` | `DOUBLE` |
| `ts` (tz-aware, one NaT) | `datetime64[us, America/New_York]` | `timestamp[us, tz=America/New_York]` | `TIMESTAMP WITH TIME ZONE` |

1. **Pandas 3 reports the text column as `str`, not `object`.** Code locating text columns by `dtype == object` stops matching. This is the most likely source of breakage in existing downstream code.
2. **That dtype converts to Arrow `large_string`** (64-bit offsets), not `string`. DuckDB and Polars accept it; consumers expecting 32-bit-offset `string` may not.
3. **`NaN` becomes an Arrow NULL.** One NaN in, `nulls=1` out. DuckDB then reports `COUNT(f) = 2` and `SUM(f) = 5.0` from `[1.5, NaN, 3.5]`. Totals agree with pandas, which also skips NaN, so arithmetic is unaffected; what is lost is the distinction — after the boundary `f IS NULL` matches that row and NaN-specific tests do not.
4. **Nullable `Int64` survives**: `nulls=1`, `SUM(ni) = 3`.
5. **Timezone instants survive the full round trip.** `2026-10-31T12:00:00-04:00` identical in pandas, DuckDB and Polars, with `ts` null count 1. Note microsecond resolution — Pandas 3 no longer forces nanoseconds.

## The `pytz` requirement and the core lock

The historical probe failed to retrieve DuckDB 2.0.0 `TIMESTAMP WITH TIME ZONE` values without `pytz`, then passed after `pytz==2026.5` was installed. This establishes a runtime requirement for the exercised retrieval path, even though the dependency compatibility check alone did not detect it.

Core policy: timezone-aware retrieval is part of the core interoperability scope. Keep `pytz==2026.5` in the current core specification; no package installation or removal is needed.

Verified on disk during maintenance:

- `requirements-py315-core-3.15.2.lock.txt`: historical 30-pin checkpoint, unchanged. Its original package inventory remains the October 27 baseline.
- `requirements-py315-core-tz-3.15.2.txt`: current specification, including the historical lock plus `pytz==2026.5`; resolves to 31 exact pins. Use this specification to reproduce the current core environment.
- `.venv3152`: 31 installed distributions. All 30 historical core pins match by normalized name and version; the sole additional distribution is `pytz==2026.5`. The current 31-package specification matches exactly.
- `requirements-py315-extended-3.15.2.lock.txt` and `.venv3152-extended`: 127 entries/distributions, compared by normalized name and version with no missing, extra or mismatched packages. Extended lock unchanged.

The October 27 checkpoint records a historical 30-package environment. The October 31 post-install environment has 31 packages. The former lock omission explains the difference; it does not independently prove the pre-install October 31 inventory. Historical checkpoint reports and release artifacts remain unchanged.

## Current maintenance checks

- `uv pip check --python .venv3152/bin/python`: 31 packages checked, all compatible. The first attempt was blocked by access to the default uv cache; retry with a temporary cache succeeded.
- Fresh in-memory DuckDB two-row probe: timezone-aware datetime preserves its UTC instant, and NULL returns as None (PASS). This is a retrieval smoke check, not a rerun of the full historical interoperability probes.
- Current core specification and installed inventory: exact 31-package name/version match. Extended lock and installed inventory: exact 127-package name/version match.
- Both historical locks match their backup bytes. Git whitespace checks cover tracked changes and the two untracked maintenance files.

## Follow-up regression checks

- `.venv3152/bin/python -m pytest -q -p no:cacheprovider tests sqlite_tests sqlalchemy_tests duckdb_tests polars_tests` (bytecode disabled, Docker integration disabled): initial run 369 passed, 1 skipped, 3 failed. All three failures were sandbox denials when appending to `logs/sync_readiness.log`. After backing up that log, rerunning `tests/test_sync_readiness.py` with write access passed all 5 tests. Across the run and targeted retry, all 372 non-skipped tests passed; this is not a single clean full-suite run.
- Seven fresh three-row probes passed from pandas through Arrow, DuckDB and Polars: categorical values, decimal, binary, nested list, struct, date and timezone-naive timestamp. Values and nulls were compared against the input Arrow representation at each downstream boundary. This does not establish preservation of every pandas dtype or metadata property.
- Categorical Arrow dictionary encoding became a plain string at the DuckDB boundary; values and nulls survived, categorical encoding did not.
- Decimal precision/scale, date32 and microsecond naive timestamp types survived the tested boundaries. DuckDB emitted an extra-copy performance warning for the DB-API Arrow conversion; no performance claim is made.
- Opt-in Docker integration was skipped. The tests were run directly to avoid overwriting `logs/validate_all.log`.

## Complete follow-up runs

A subsequent single full standard run of `tests sqlite_tests sqlalchemy_tests duckdb_tests polars_tests` using `.venv3152/bin/python -m pytest -q -p no:cacheprovider` passed: **372 passed, 1 skipped**. Docker integration was disabled and bytecode writes were disabled. This supersedes the earlier split-run qualification for the standard suite.

The same selection with interpreter flags `-X warn_default_encoding -W error` failed: **370 passed, 2 failed, 1 skipped**, with an additional unraisable-exception traceback during shutdown. The captured failures are `ResourceWarning` / `PytestUnraisableExceptionWarning` for unclosed SQLite connections. Their delayed finalization surfaced during SQLAlchemy ORM and DuckDB pandas tests; those locations alone do not establish which test opened each connection. The standard suite pass does not establish warning-clean operation. No test code or warning filters were changed.

SHA-256 inventories before and after both runs confirmed all **133 files under reports/ and releases/** were unchanged. The readiness log and this report were backed up before the runs. Full output and command arguments are retained in the Codex outputs directory `full-regression-20261031_200956`.

## Pending

- SQLite connection cleanup resolved in the follow-up below; retain broader dtype and extended-stack coverage as future work.

- Expand dtype regression coverage beyond the small examples; include categorical metadata preservation and boundary cases. The previously listed missing dtype families now have value/null smoke coverage.
- Broader extended-stack behavioral validation remains separate from the completed inventory reconciliation.

## Maintenance changes

- Corrected this report's scope and separated historical evidence from current inventory checks.
- Added `requirements-py315-core-tz-3.15.2.txt` as the current 31-package core specification. Historical core and extended locks, baselines and release artifacts were preserved.
- Timestamped backups of the original report and both locks were saved outside the repository in the Codex maintenance outputs directory.
- No dependencies installed, upgraded or removed. Nothing staged, committed or pushed.

## SQLite cleanup resolution

The core, ORM, reflection and transaction SQLAlchemy tests now dispose each engine in a `finally` block, after connection/session scopes finish. Returning a connection to the pool did not close the underlying SQLite database; engine disposal makes cleanup deterministic even after assertion failures. Nine test functions across four files were updated without changing their assertions or suppressing warnings.

Verification with `.venv3152` after the fix:

- Targeted strict SQLAlchemy suite: 11 passed.
- Full standard suite (`tests sqlite_tests sqlalchemy_tests duckdb_tests polars_tests`): 372 passed, 1 skipped.
- Same full selection with `-X warn_default_encoding -W error`: 372 passed, 1 skipped, exit 0, including shutdown. This supersedes the earlier strict-warning failure; its evidence remains above.
- Syntax checks passed. Installed repository Black and Ruff checks passed for all four changed Python files.
- SHA-256 verification: historical reports/releases and the separately updated `KNOWN_ISSUES.md` unchanged.
- Backups, full test logs and command arguments: Codex outputs `sqlite-cleanup-20261031_202507`. No dependency changes, staging, commits or pushes were performed by this maintenance pass.

## Permanent dtype regression coverage

`duckdb_tests/test_duckdb_arrow_dtypes.py` now contains seven permanent cases: decimal, binary, nested list, struct, date, microsecond timezone-naive timestamp and ordered categorical data. Three-row examples assert explicit expected values and null placement. Type checks preserve decimal precision/scale, date/timestamp distinction and nested element types while allowing Polars large offsets for binary/list exports.

The categorical case records dictionary-to-string conversion, including loss of an unused category and category ordering, then verifies explicit restoration using an externally retained pandas CategoricalDtype. This tests the documented workaround; automatic categorical metadata preservation is still unsupported in the observed path.

The new seven cases passed individually under strict warning flags. The full local strict-warning selection subsequently passed: **379 passed, 1 skipped**. Docker integration remains skipped. No CI workflow or dependencies were changed; the new tests are part of the DuckDB compatibility suite, not the existing CI repository-only selection. Backups and full output: Codex outputs `dtype-regression-20261031_203049`. Historical reports/releases remained unchanged.
