# luau-obfuscator

A source-to-source obfuscator for **Roblox Luau code you own or are
authorized to protect**. It parses Luau into an AST and applies
scope-aware, behavior-preserving transformations, inspired in spirit by
commercial tools such as Luraph.

> **No obfuscator is unbreakable.** This tool raises the cost of *casual*
> reverse engineering (reading, search, copy-paste theft). A determined
> analyst with a Luau runtime can always recover behavior. The design goal
> is *measurable resistance with provable semantic preservation*, not
> secrecy guarantees.

It is written in Lua 5.1, which is also the closest execution model to
Luau's core runtime (doubles-only numbers, prototype-style metatables,
closures/upvalues, multiple returns, varargs). That lets the test suite
execute the original **and** the obfuscated program and assert identical
behavior — the only honest basis for a preservation claim.

---

## Status: working vs. planned

| Capability | Status |
|---|---|
| Luau lexer (hex/binary/`_` numbers, all escapes, long strings, interpolation) | **Working** |
| Recursive-descent parser → AST (full statement/expression grammar) | **Working** |
| Type annotations, generics, `::` assertions, `->` function types | **Working** (parsed, then erased) |
| Compound assignment (`+= -= *= /= %= ^= ..=`), `continue` | **Working** (parsed; preserved as valid Luau) |
| Scope-aware resolution (locals, params, upvalues, shadowing, capture) | **Working** |
| Local renaming with configurable exclusions (3 name styles) | **Working** |
| Byte-preserving string encoding (additive keystream cipher + decoder) | **Working** |
| Safe constant transforms (exact integer splits, optional booleans) | **Working** |
| Reproducible output (seeded PRNG) | **Working** |
| Presets (development / balanced / maximum) | **Working** |
| Output-size limit enforcement | **Working** |
| Private symbol maps (JSON, never embedded) | **Working** |
| CLI | **Working** |
| Differential + unit test suite, benchmark harness | **Working** |
| **Selective control-flow transformation** | **Planned (Stage 2)** — inert stub |
| **VM-based virtualization tier** | **Planned (Stage 2)** — inert stub |

The two Stage 2 passes exist as **verified no-ops**: enabling them cannot
change program behavior. They ship for real only once each has its own
passing differential suite. See `src/passes/controlflow.lua` and
`src/passes/virtualize.lua` for their planned designs and honest limits.

---

## Architecture

```
source ──▶ lexer ──▶ parser ──▶ AST ──▶ resolver (scopes/symbols)
                                              │
            ┌─────────────────────────────────┤  transformation passes
            ▼                                  ▼  (ordered)
   rename_locals   numbers   [controlflow*]  [virtualize*]  encode_strings
            │                                                    │
            └──────────────────────▶ emitter ──▶ obfuscated Luau + symbol map
                                                 (* = Stage 2 stubs)
```

- **`src/lexer.lua`** — tokenizes Luau. Decodes string/number literals to
  their exact runtime values so strings can be re-encoded byte-for-byte.
  `continue`/`type`/`export` are emitted as `Name` tokens (they are
  *contextual* in Luau, not reserved).
- **`src/parser.lua`** — recursive descent producing a tagged AST. Includes
  a structural type-expression parser; type syntax is consumed (so a
  misplaced type is a real error) and then **erased**, because Luau ignores
  types at runtime.
- **`src/ast.lua`** — `Symbol` objects (one per binding, shared by
  declaration and all references) and a generic child walker.
- **`src/scope.lua`** — builds nested lexical scopes honoring Lua's exact
  rules (`local x = x` sees the outer `x`; `local function f` is visible in
  its own body; `repeat…until` sees body locals; per-iteration loop
  variables; method `self` pinned). Attaches a `Symbol` to every binding
  and resolves every `Name` to a symbol or a global.
- **`src/emitter.lua`** — AST → Luau with precedence-aware parenthesization
  and byte-exact string output. Prints each binding through its `Symbol`,
  so renaming is a single mutation.
- **`src/passes/*`** — the transformations (below).
- **`src/pipeline.lua`** — orders the passes, allocates collision-free
  names for injected code, enforces the size limit, and builds the symbol
  map.
- **`src/config.lua`** — presets, limits, exclusions.

---

## Supported syntax

Full Lua 5.1 grammar **plus** the Luau extensions:

- Type annotations on locals, parameters, function returns, loop variables.
- Generic parameters: `function f<T, U...>(…)`, `type Name<A, B = X> = …`.
- Type assertions `expr :: Type`; function types `(A, B) -> C`; table
  types `{ T }`, `{ [K]: V }`, named-field tables; unions `A | B`,
  intersections `A & B`, optionals `T?`; `typeof(expr)`.
- `type` / `export type` aliases (contextual).
- Compound assignment: `+=  -=  *=  /=  %=  ^=  ..=`.
- `continue` (contextual).
- String interpolation: `` `text {expr} text` ``.
- Numbers: decimal, hex (`0x`, incl. `p` exponent), binary (`0b`), and
  `_` digit separators.
- String escapes: `\a \b \f \n \r \t \v \\ \" \'`, `\ddd`, `\xHH`, `\z`,
  `\u{…}`, and long brackets `[[ … ]]`, `[==[ … ]==]`.

Luau has no `goto`/labels and no bitwise operators; those are
intentionally absent.

---

## Transformations

### Local renaming (`rename_locals`)
Every renameable binding gets a **unique** fresh identifier. Uniqueness is
the safety invariant: distinct symbols can never merge, so no reference is
captured by the wrong binding and no local accidentally shadows a global.
Generated names avoid keywords, every referenced global, pinned/kept
originals, and your `--exclude` list. Styles: `confuse` (lookalike
`Il1o_`), `hex` (`_0x…`), `min` (`a, b, …`).

**Preserved automatically:** globals (Roblox APIs like `game`, `workspace`,
`Instance`, `task`, `print`), all table **field** names (so module
interfaces such as `M.foo` and method names survive), and a method's
implicit `self`.

### String encoding (`encode_strings`)
Each literal becomes a call to a small injected decoder that rebuilds the
**exact** bytes. The cipher is an additive mod-256 keystream from a MINSTD
generator seeded per-string:

```
cipher[i] = (plain[i] + K_i) % 256      -- encoder (this tool)
plain[i]  = (cipher[i] - K_i) % 256      -- decoder (runtime)
```

MINSTD products stay below 2^53, so the keystream is **exact integer
arithmetic**, computed identically in Lua 5.1 and Luau, with no `bit32`
dependency. All 256 byte values round-trip (tested).

### Constant transforms (`numbers`)
Integer literals (`|n| < 2^51`) are rewritten as equivalent arithmetic
that is **exact** in IEEE-754 doubles, so the value is bit-identical.
Floats are left alone (splitting risks rounding). `true`/`false` can
optionally become constant comparisons.

---

## Install / requirements

- A Lua 5.1-compatible interpreter (`lua5.1`, `luajit`, or `luau` for
  running the *output*). The tool itself runs on `lua5.1`:
  ```bash
  sudo apt-get install lua5.1     # Debian/Ubuntu
  ```
No third-party libraries.

## CLI usage

```bash
# Balanced preset to stdout
bin/obfuscate examples/sample.luau

# Maximum protection, reproducible, with stats and a private symbol map
bin/obfuscate -p maximum -s release-1 \
  -m build/sample.map.json --stats \
  examples/sample.luau -o build/sample.obf.luau

# Keep specific locals readable; disable a pass
bin/obfuscate --exclude Config,RemoteName --no-numbers in.luau -o out.luau

# From stdin
cat in.luau | bin/obfuscate -p balanced -
```

Options: `-o/--out`, `-p/--preset`, `-s/--seed`, `-m/--map`,
`--exclude A,B`, `--no-strings`, `--no-numbers`, `--no-rename`,
`--max-size-factor N`, `--stats`, `-h/--help`.

### Drag-and-drop launcher

For a no-typing workflow use the launchers at the project root.

**Windows** — `start.bat`:
- Double-click it: a window opens; drag a `.lua`/`.txt` file into the
  window and press Enter.
- Or drag file(s) straight onto `start.bat`'s icon.

**macOS / Linux** — `start.sh`:
```bash
./start.sh                      # opens a prompt; drag a file in + Enter
./start.sh path/to/file.lua     # or pass files directly
```

Each input produces `<name>.obf.lua` and a private `<name>.map.json` next
to it. Override with env vars, e.g. `PRESET=maximum SEED=rel-1 ./start.sh`.

The launchers need a Lua interpreter on PATH to *run* the tool (Windows has
none by default). `start.bat` auto-detects `lua`/`luajit` and, if missing,
prints the one command to install it (`scoop install lua`,
`choco install lua`, or drop `lua.exe` in a `lua\` folder beside the bat).

### Library usage

```lua
package.path = "src/?.lua;src/passes/?.lua;" .. package.path
local Config   = require("config")
local Pipeline = require("pipeline")

local cfg = Config.build("balanced", { seed = "my-seed",
  rename = { exclude = { PublicApi = true } } })
local result = Pipeline.obfuscate(sourceString, cfg)
print(result.code)        -- obfuscated Luau
-- result.symbolMap: { newName -> { original, kind, captured } }  (private)
-- result.stats:     byte counts, size factor, per-pass counts
```

---

## Presets

| Preset | Rename | Strings | Numbers | Size limit | Use |
|---|---|---|---|---|---|
| `development` | min names | off | off | 3x | debugging, readable diffs |
| `balanced` | confuse | on (len ≥ 2) | 50% | 8x | default for shipping |
| `maximum` | confuse | on (len ≥ 1) | 90% + booleans | 15x | strongest baseline |

Every field is overridable (see `src/config.lua`).

### Limits
- `maxSizeFactor` — **enforced**: obfuscation fails loudly if output
  exceeds this multiple of input bytes.
- `maxStartupOverheadMs`, `maxRuntimeSlowdown` — **advisory budgets**
  checked by `tests/bench.lua` (they cannot be known statically).

---

## Symbol maps (debugging)

`--map FILE` writes a private JSON map from each generated name back to its
original (with binding kind and capture flag). It is **never** embedded in
distributed output. Keep it with your build artifacts to interpret stack
traces or logs from obfuscated code. Treat it like a source map: do not
ship it.

---

## Testing

```bash
lua5.1 tests/run.lua      # unit + differential behavior tests (exit != 0 on failure)
lua5.1 tests/bench.lua    # overhead measurements vs. preset limits
```

The differential corpus (`tests/run.lua`) executes each program and its
obfuscated form under every preset and several seeds, comparing return
values and `print` output. It covers closures/upvalues, shadowing,
recursion and mutual recursion, all loop kinds, tables, metatables
(`__index/__add/__eq/__tostring`), method calls, string operations, a full
256-byte fidelity blob, varargs, multiple returns and truncation,
evaluation order with side effects, and assignment-target forms. Luau-only
syntax is covered by parse→emit→re-parse fixed-point tests and
interpolation-lowering equivalence.

---

## Roblox compatibility & assumptions

- Output uses only standard Luau/Lua globals and libraries (`string`,
  `table`, `setmetatable`, `tostring`, `select`, `ipairs`/`pairs`). It adds
  no runtime dependency and **no network/remote loader**.
- String interpolation is lowered to `"…" .. tostring(expr) .. "…"`. This
  matches Luau's documented `tostring`-style conversion for interpolation.
  *Assumption/limitation:* if your code locally rebinds `tostring` with
  non-standard semantics, verify interpolated results.
- Compound assignment and `continue` are preserved verbatim (valid Luau),
  not lowered — so `t[f()] += 1` still evaluates `f()` exactly once.
- Type information is erased. This is safe for execution (Luau ignores
  types at runtime) but means the output is untyped; keep your typed
  source as the source of truth.
- Numbers are doubles on both Lua 5.1 and Luau, so constant transforms are
  bit-exact across both.

## Scope and ethics (by design, not configurable)

This tool deliberately contains **no** remote/HTTP loaders, no exploit or
executor APIs, no credential or filesystem access, and no anti-analysis or
anti-debugging features that would interfere with security tooling. It is
for protecting code you own or are authorized to protect. It will not help
hide malware, and it makes no secrecy guarantee.

## Project layout

```
luau-obfuscator/
├── bin/obfuscate            # CLI (lua)
├── src/
│   ├── lexer.lua  parser.lua  ast.lua  scope.lua  emitter.lua
│   ├── rng.lua  config.lua  pipeline.lua  json.lua
│   └── passes/
│       ├── rename_locals.lua  encode_strings.lua  numbers.lua
│       └── controlflow.lua    virtualize.lua        # Stage 2 stubs
├── tests/run.lua  tests/bench.lua
├── examples/sample.luau
└── README.md
```

## License

Dedicated to your own use for code you own or are authorized to protect.
No warranty.
