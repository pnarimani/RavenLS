# Building

## Server

You need `make` and the [Odin compiler](https://odin-lang.org/docs/install/) on your `PATH`. RavenLS is developed and tested with `dev-2026-12a`.

```sh
git clone https://github.com/pnarimani/RavenLS.git ravenls
cd ravenls
make release
```

This creates `bin/ravenls`. Put it on your `PATH`, or [tell your editor](EDITORS.md) where it is.

| Platform | State |
| --- | --- |
| macOS on Apple silicon | Developed and tested here |
| Linux on x86-64 | Tested on every pull request |
| Windows | Not tested |

## VS Code extension

Needs Node.js 24 or newer. Creates `bin/ravenls-<platform>.vsix`, such as `bin/ravenls-darwin-arm64.vsix`, with the server inside.

```sh
make vsix
```

## JetBrains plugin

Needs IntelliJ IDEA 2026.1, which also brings Java. Creates `bin/ravenls-jetbrains.zip`, with the server inside.

```sh
DOWNLOAD=1 make jetbrains-zip
```

- `DOWNLOAD=1` allows the build to download Gradle, the Kotlin compiler and libraries into `bin/`. Later builds work without it.
- On macOS, the IDE is found in the `Applications` folders. On Linux, or for another installation, pass its folder: `IDEA=<path>`.

The Neovim configuration needs no build.

## Tests

| Command | What it does |
| --- | --- |
| `make test` | Unit, integration and end-to-end tests |
| `make unit ONLY=unit_tests.some_test` | One test. `integration` and `e2e` work the same way |
| `make asan`, `make tsan` | The tests with the address or thread sanitizer |
| `make bench` | The [benchmarks](../bench), which fail when a limit is missed |
| `make bench ONLY='edit to hover\|edit to members'` | Only the benchmarks whose name contains one of these |
| `make all` | A debug build and all of the above |
| `make libraries` | Formats all of `base`, `core` and `vendor` and checks the result |
| `make semantics` | Compares what names mean to RavenLS and to the compiler |
| `make editors` | Builds the plugins and tests the server in all three editors |
| `make clean` | Deletes `bin`, including downloads |

`make bench` generates the `small`, `large` and `huge` workspaces with `tools/make_workspace` and makes `odin` from your Odin installation, all under `bin/bench`. `odin run tools/make_workspace -- <packages> <files per package> <lines per file> <name>` writes a workspace of another size to `bin/bench/<name>`. `make bench RECORD=1` replaces the numbers in [bench/baseline.json](../bench/baseline.json) that runs are compared with. The limits are in [bench/limits.json](../bench/limits.json). Each names a benchmark, what is measured and the most allowed. They are for a computer with 8 performance cores and 16 GiB, and `serving_calls_per_run` counts the file system calls of the threads that serve requests.

`make editors` skips editors that are not installed, says so, and never touches your own editor settings. `DOWNLOAD=1 make jetbrains-test` also runs JetBrains' plugin verifier, which downloads about 1.2 GB the first time.
