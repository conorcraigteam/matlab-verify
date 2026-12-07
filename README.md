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

`just verify-quiet` prints only issue lines and one summary line.

## Self-test

```sh
just selftest
```

Proves every check catches its `sample_bad` case and the clean target passes.
