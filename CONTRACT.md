# Verification contract

Minimum MATLAB is **R2024a**. Every MATLAB function, option and validator used by
the runner or by checked code must exist in R2024a. No paid add-ons.

## MATLAB checks

- Each check is standalone: `issues = verify.checks.<name>(files, cfg)` in
  `matlab/+verify/+checks/<name>.m`.
- `files`: string array of `.m` paths. `cfg`: decoded `config/verify.json`
  (`jsondecode(fileread(...))`).
- `issues`: struct array (possibly 0x1) with fields
  `file, line, column, severity, check, id, message`.
  - `file` string (path as given), `line`/`column` double (0 if unknown),
  - `severity` `"error"` or `"warning"` (anything else, e.g. `"info"`, is dropped),
  - `check` the check name, `id` a short stable id (e.g. `FCNLL`, `cycle`),
  - `message` must tell the reader how to fix it.
- Helper: `verify.issue(file, [line col], severity, check, id, message)` builds one.

## Tests

Tests are not assumed to live in one folder. From the selected files the tests
check takes the function and class names they define, `git grep`s those names,
keeps files that are tests (`matlab.unittest.TestCase`, `functiontests`, or a
`methods (Test)` block), then confirms with
`matlab.codetools.requiredFilesAndProducts(..., 'toponly')` on that candidate
set only. A test stays when its required files intersect the selected set.
It does not call `requiredFilesAndProducts` on the whole repository.
The tag filter stays `fast`.

## Runner

`verify.run(checkNames, files)` runs the listed checks in ONE MATLAB session.
A listed check whose function file is missing is skipped with a warning.
Exception: test methods of `matlab.unittest.TestCase` subclasses cannot have
`arguments` blocks (MATLAB throws
`MATLAB:unittest:TestCase:FunctionArgumentValidationNotSupported`).

## Non-MATLAB checks

Checks live in `tools/checks/<name>.ps1`. Style runs MISS_HIT
(`python -m miss_hit_core.mh_style`).

## Baselines

`baselines/<check>.txt`: sorted unique lines `file: severity: [check/id] message`
(no line/column). Empty or missing baseline = nothing accepted.

## Adding a check

1. Write `matlab/+verify/+checks/<name>.m`.
2. Add `<name>` to `matlab_checks` in the `Justfile` (one line).

## Reserved (owned by the types worker; do not edit here)

- `matlab/+verify/+checks/types.m`, `matlab/+verify/+checks/naming.m`
- `matlab/+verify/+types/`, `matlab/+verify/+mtree/`
