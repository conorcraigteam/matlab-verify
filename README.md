# matlab-verify

MATLAB checks for changed source. Minimum MATLAB is R2024a. The full contract is [CONTRACT.md](CONTRACT.md).

## Verify

```sh
just verify
```

Paths are optional.

## Self-test

```sh
just selftest
```

## When MATLAB is not installed

Style needs MISS_HIT (`python -m miss_hit_core.mh_style`). If MISS_HIT cannot start, style prints `not-run` with that reason.

MATLAB-only checks are verified on a MATLAB machine, not on this VM.

## Planned work

Work is tracked in GitHub issues.

- [#5](https://github.com/conorcraigteam/matlab-verify/issues/5) — CI: run the free (non-MATLAB) verify subset on every PR.
