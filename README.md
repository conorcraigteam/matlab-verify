# matlab-verify

MATLAB checks for changed source. Minimum MATLAB is R2024a. The full contract is [CONTRACT.md](CONTRACT.md).

## Verify

```sh
just verify
```

Paths are optional.

- No path: `.m` files git shows as edited (staged and unstaged). When the working tree is clean, the `.m` files in this branch's diff against its base.
- With paths: only those paths. A folder means the `.m` files under it.

The run never defaults to the whole tree.

`just verify-quiet` prints the file set and file list, issue lines, any `not-run` check lines, and one summary line. More than 40 issue lines are grouped by file and check.

## Self-test

```sh
just selftest
```

Proves the `sample_bad` cases for parse, lint, compat, complexity, deps, style, and tests, and that `matlab` and `sample` pass. Those proofs run when MATLAB is installed. Without MATLAB, `just selftest` still runs the no-MATLAB probe below and does not pass. Types and naming have no `sample_bad` case.

## When MATLAB is not installed

Style does not need MATLAB. It runs with MISS_HIT (`python -m miss_hit_core.mh_style`).

Checks that need MATLAB are parse, lint, compat, complexity, deps, tests, types, and naming. When `matlab` is not on `PATH` and the runner's MATLAB executable is not installed, `just verify` and `just selftest` print one line per check. A check is never left out:

```
-- parse       not-run (needs MATLAB)
-- style       ran,   0 issue(s),   0.1s
```

Style prints `ran` when MISS_HIT can be imported and the style script returns, including when it reports zero issues. If MISS_HIT cannot start, style prints `not-run` with that reason. With files selected and no MATLAB, style still runs. With an empty file set and no MATLAB, style prints `not-run (no files)`.

Exit status of `just verify` and `just selftest`:

- `PASS`, exit 0: no check failed and none is `not-run`.
- `partial`, exit 2: at least one check is `not-run`, and no check failed.
- `FAIL`, exit 1: a check that ran reported an error. Not-run checks do not hide that.

On a machine with MATLAB, an empty file set prints `skipped (no files)` for style. That skip is not `not-run`; the MATLAB checks still run, and the run is `PASS` when they report nothing.

MATLAB-only checks are verified on a MATLAB machine, not on this VM.

## Planned work

Work is tracked in GitHub issues.

- [#5](https://github.com/conorcraigteam/matlab-verify/issues/5) — CI: run the free (non-MATLAB) verify subset on every PR.
