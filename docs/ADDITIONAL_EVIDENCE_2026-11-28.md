# Additional Evidence — Airflow Triggerer, MLflow Server and Registry, Ray (2026-11-28)

**Status:** confirmed on the scored platform (macOS) the same day as the Linux runs. **The 3.15.2 score is unchanged at 97% PROVISIONAL**: Airflow and MLflow were already PASS, so this closes the stated gaps rather than moving the percentage.

## Platform caveat

The first runs were on Linux aarch64 (CPython 3.15.2, installed with uv), which is not the scored platform, and are recorded as corroboration. The same probes were then run on the scored platform (macOS 27.2.1 arm64, CPython 3.15.2, fresh stock-install venvs) with `scripts/run_macos_reruns.sh`; all four passed (see "macOS confirmation").

## Results

| Gap listed in the 97% evidence | Result (Linux aarch64) | Transcript |
|---|---|---|
| Airflow triggerer not run | Linux PASS (macOS PASS below): dag-processor, scheduler, triggerer and api-server up; a deferrable sensor deferred, the triggerer resumed it, the downstream task ran on 3.15.2; api-server reported the triggerer healthy; no tracebacks | `docs/evidence/airflow_triggerer_py3.15.2_linux_2026-11-28.txt` |
| (control for the above) | Without the triggerer the same DAG stays deferred and the run times out (probe exits 1), so the probe can fail | `docs/evidence/airflow_triggerer_negative_control_py3.15.2_linux_2026-11-28.txt` |
| MLflow server and registry not tested | Linux PASS (macOS PASS below): `mlflow server` (SQLite backend, artifact proxy) healthy; params, metrics and an artifact through the proxy; scikit-learn model registered, aliased, loaded back via `models:/…@champion` with prediction parity; run and model search | `docs/evidence/mlflow_server_py3.15.2_linux_2026-11-28.txt` |
| Ray source build not tried | Not built. PyPI's latest Ray (2.60.1) still has only cp310–cp314 wheels and no sdist; `uv pip install ray` on 3.15.2 is unsatisfiable. Ray stays BLOCKED | `docs/evidence/ray_cp315_check_linux_2026-11-28.txt` |

### Why Ray was not built from source

A source build needs Bazel, the full Ray C++/Cython toolchain and several GB of RAM and disk for a multi-hour compile. The sandbox has 4 cores, about 3 GB of RAM and 3.6 GB of free disk, and the result would be Linux evidence for a package whose scored platform is macOS. Reusing a cp314 wheel's compiled `_raylet` extension is not an option, because it is built for the CPython 3.14 ABI. If you want to attempt it, do it on the MacBook following the upstream build instructions; a successful build with a working `ray.init()` and a remote task would be Functional evidence, but a self-built wheel is not a published cp315 wheel and should be recorded as such, not as an upstream fix.

## macOS confirmation (scored platform, 2026-11-28 08:02 EST)

`scripts/run_macos_reruns.sh` on macOS 27.2.1 arm64, CPython 3.15.2, fresh venvs, stock installs:

| Probe | Result | Transcript |
|---|---|---|
| MLflow core probes (rerun) | 4/4 PASS, `uv pip check` clean (88 packages) | `mlflow_py3.15.2_macos_arm64_2026-11-28_rerun2.txt` |
| Airflow services (rerun) | PASS | `airflow_services_py3.15.2_macos_arm64_2026-11-28_rerun2.txt` |
| MLflow server + registry | 4/4 PASS, no server traceback | `mlflow_server_py3.15.2_macos_arm64_2026-11-28.txt` |
| Airflow triggerer | PASS: deferred, resumed by the triggerer, task ran on 3.15.2, triggerer healthy, no tracebacks | `airflow_triggerer_py3.15.2_macos_arm64_2026-11-28.txt` |

All under `docs/evidence/`. The first two are second runs of probes already evidenced earlier the same day, so they repeat rather than extend that evidence.

**Overwrite incident, recorded for honesty.** The runner named its transcripts by date only, so this same-day rerun overwrote the two committed, hash-pinned transcripts (`mlflow_py3.15.2_macos_arm64_2026-11-28.txt`, `airflow_services_py3.15.2_macos_arm64_2026-11-28.txt`) in the working tree. The originals were restored from git (digests `d96fecb9…f118` and `17a58826…8be8` match the earlier record) and the new runs were kept as the `_rerun2` files. The runner now adds a time suffix instead of overwriting.

## A bug fixed along the way

`AIRFLOW_PROBE_PORT` was documented in `scripts/probe_airflow_services_py315.sh` but never reached the api-server, which always listens on 8080, so any other port failed the health check ("api-server never became healthy"). Both Airflow probes now pass `--port`. The 94% and 97% macOS runs used the default port and are unaffected.

## Limits

- Linux and macOS arm64 only, with a temporary SQLite database.
- The triggerer probe uses the bundled `standard` provider's `TimeDeltaSensorAsync` only, with the default executor and a temporary SQLite metadata database. No Celery/Kubernetes executors, no persistent deployment.
- The MLflow server probe uses a local SQLite backend and the artifact proxy, not PostgreSQL, S3 or authentication.

## Integrity (SHA-256)

| File | SHA-256 |
|---|---|
| `airflow_triggerer_py3.15.2_linux_2026-11-28.txt` | `5b0cac3940f139b3d6f0e3ac69a971e6312d5b823f29cf8f88e8bb9252279635` |
| `airflow_triggerer_negative_control_py3.15.2_linux_2026-11-28.txt` | `390180d712276299bdf3aac21bd4ac538c91af0d60d3c0513be69b2e406bc65f` |
| `mlflow_server_py3.15.2_linux_2026-11-28.txt` | `e48195662fa1cefa8832dc4678e7587abc05c9231058761c093f740d8d0095f7` |
| `ray_cp315_check_linux_2026-11-28.txt` | `1595d834ffc576a53cb4559a728b49be47a7b7f222e431c1f6294e132b4fb3bb` |
| `mlflow_py3.15.2_macos_arm64_2026-11-28_rerun2.txt` | `37156cdb3f5603790d2ffa0c1a8aa4d2627d8d4c65f7db7b3789579731fb73d0` |
| `airflow_services_py3.15.2_macos_arm64_2026-11-28_rerun2.txt` | `221c0e6094f88a63a389d29c569f79988e539d315deaad20e10bfbc02c4970e3` |
| `mlflow_server_py3.15.2_macos_arm64_2026-11-28.txt` | `1c19d3d83da45c4c0fb76b4e83d4749f2480d4a166a53b49480f57a287f962de` |
| `airflow_triggerer_py3.15.2_macos_arm64_2026-11-28.txt` | `cea5ecc10ef31ca366a3316835ce4a2775079b2fa2a3916255d574de7479fa20` |
