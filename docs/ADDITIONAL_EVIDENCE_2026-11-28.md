# Additional Evidence — Airflow Triggerer, MLflow Server and Registry, Ray (2026-11-28)

**Status:** corroborating evidence only. **The 3.15.2 score is unchanged at 97% PROVISIONAL.**

## Platform caveat

Everything below ran on Linux aarch64 (CPython 3.15.2, installed with uv), not on the scored platform (macOS 27.2.1 arm64). Per the repository's evidence standard, evidence from another platform is recorded at its true level and does not move the score. `scripts/run_macos_reruns.sh` now also runs the two new probes, so one command on the MacBook produces scored-platform transcripts (see "To score these on macOS").

## Results

| Gap listed in the 97% evidence | Result (Linux aarch64) | Transcript |
|---|---|---|
| Airflow triggerer not run | PASS: dag-processor, scheduler, triggerer and api-server up; a deferrable sensor deferred, the triggerer resumed it, the downstream task ran on 3.15.2; api-server reported the triggerer healthy; no tracebacks | `docs/evidence/airflow_triggerer_py3.15.2_linux_2026-11-28.txt` |
| (control for the above) | Without the triggerer the same DAG stays deferred and the run times out (probe exits 1), so the probe can fail | `docs/evidence/airflow_triggerer_negative_control_py3.15.2_linux_2026-11-28.txt` |
| MLflow server and registry not tested | PASS: `mlflow server` (SQLite backend, artifact proxy) healthy; params, metrics and an artifact through the proxy; scikit-learn model registered, aliased, loaded back via `models:/…@champion` with prediction parity; run and model search | `docs/evidence/mlflow_server_py3.15.2_linux_2026-11-28.txt` |
| Ray source build not tried | Not built. PyPI's latest Ray (2.60.1) still has only cp310–cp314 wheels and no sdist; `uv pip install ray` on 3.15.2 is unsatisfiable. Ray stays BLOCKED | `docs/evidence/ray_cp315_check_linux_2026-11-28.txt` |

### Why Ray was not built from source

A source build needs Bazel, the full Ray C++/Cython toolchain and several GB of RAM and disk for a multi-hour compile. The sandbox has 4 cores, about 3 GB of RAM and 3.6 GB of free disk, and the result would be Linux evidence for a package whose scored platform is macOS. Reusing a cp314 wheel's compiled `_raylet` extension is not an option, because it is built for the CPython 3.14 ABI. If you want to attempt it, do it on the MacBook following the upstream build instructions; a successful build with a working `ray.init()` and a remote task would be Functional evidence, but a self-built wheel is not a published cp315 wheel and should be recorded as such, not as an upstream fix.

## A bug fixed along the way

`AIRFLOW_PROBE_PORT` was documented in `scripts/probe_airflow_services_py315.sh` but never reached the api-server, which always listens on 8080, so any other port failed the health check ("api-server never became healthy"). Both Airflow probes now pass `--port`. The 94% and 97% macOS runs used the default port and are unaffected.

## Limits

- Linux only; not scored. Triggerer and server behavior on macOS is unconfirmed until the runner is executed there.
- The triggerer probe uses the bundled `standard` provider's `TimeDeltaSensorAsync` only, with the default executor and a temporary SQLite metadata database. No Celery/Kubernetes executors, no persistent deployment.
- The MLflow server probe uses a local SQLite backend and the artifact proxy, not PostgreSQL, S3 or authentication.

## To score these on macOS

```bash
cd ~/Projects/python315_test
bash scripts/run_macos_reruns.sh      # ~5 minutes; writes four transcripts and prints SHA-256 values
```

Then record the printed digests in this file and, if all four pass, update the evidence JSON and re-ingest per `docs/RELEASE_PROCESS.md`. Airflow and MLflow are already PASS, so closing these gaps on macOS strengthens their evidence but does not change the percentage.

## Integrity (SHA-256)

| File | SHA-256 |
|---|---|
| `airflow_triggerer_py3.15.2_linux_2026-11-28.txt` | `5b0cac3940f139b3d6f0e3ac69a971e6312d5b823f29cf8f88e8bb9252279635` |
| `airflow_triggerer_negative_control_py3.15.2_linux_2026-11-28.txt` | `390180d712276299bdf3aac21bd4ac538c91af0d60d3c0513be69b2e406bc65f` |
| `mlflow_server_py3.15.2_linux_2026-11-28.txt` | `e48195662fa1cefa8832dc4678e7587abc05c9231058761c093f740d8d0095f7` |
| `ray_cp315_check_linux_2026-11-28.txt` | `1595d834ffc576a53cb4559a728b49be47a7b7f222e431c1f6294e132b4fb3bb` |
