-- Test runner: unit tests + differential behavior tests.
--
-- Differential tests are the core correctness evidence: each program is
-- executed as-is and after obfuscation (every preset x several seeds), in
-- a sandbox that records both return values and print() output, and the
-- two must be byte-identical. Run with:  lua5.1 tests/run.lua
--
-- The corpus is restricted to the Lua 5.1-runnable subset so BOTH the
-- original and the output can execute here. Luau-only syntax (continue,
-- compound assignment, type annotations, string interpolation) is covered
-- separately by parser/emitter stability and lowering tests below.

local here = (arg[0] or ""):match("^(.*)[/\\][^/\\]+$") or "."
local base = here .. "/.."
package.path = base .. "/src/?.lua;" .. base .. "/src/passes/?.lua;"
  .. base .. "/tests/?.lua;" .. package.path

local Config = require("config")
local Pipeline = require("pipeline")
local Parser = require("parser")
local Emitter = require("emitter")
local Resolver = require("scope")
local stringsPass = require("encode_strings")

local pass, fail = 0, 0
local failures = {}

local function check(name, ok, detail)
  if ok then
    pass = pass + 1
  else
    fail = fail + 1
    failures[#failures + 1] = name .. (detail and ("  -- " .. detail) or "")
    io.write("FAIL  " .. name .. (detail and ("\n      " .. detail) or "") .. "\n")
  end
end

---------------------------------------------------------------------------
-- Sandbox execution: capture return values + prints.
---------------------------------------------------------------------------

local function serialize(v, seen)
  local t = type(v)
  if t == "table" then
    seen = seen or {}
    if seen[v] then return "<cycle>" end
    seen[v] = true
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local parts = {}
    for _, k in ipairs(keys) do
      parts[#parts + 1] = serialize(k, seen) .. "=" .. serialize(v[k], seen)
    end
    return "{" .. table.concat(parts, ",") .. "}"
  elseif t == "number" then
    return string.format("%.17g", v)
  elseif t == "string" then
    return string.format("%q", v)
  else
    return tostring(v)
  end
end

local function runSandboxed(code)
  local prints = {}
  local env = setmetatable({
    print = function(...)
      local n = select("#", ...)
      local parts = {}
      for i = 1, n do parts[i] = tostring((select(i, ...))) end
      prints[#prints + 1] = table.concat(parts, "\t")
    end,
  }, { __index = _G })
  local f, err = loadstring(code, "test-chunk")
  if not f then return { ok = false, err = "load: " .. tostring(err) } end
  setfenv(f, env)
  local packed = { pcall(f) }
  local ok = packed[1]
  local rets = {}
  for i = 2, #packed do rets[#rets + 1] = serialize(packed[i]) end
  return { ok = ok, err = ok and nil or packed[2],
    rets = table.concat(rets, "|"), prints = table.concat(prints, "\n") }
end

local function sameBehavior(a, b)
  if a.ok ~= b.ok then return false, "ok mismatch (" .. tostring(a.ok)
    .. " vs " .. tostring(b.ok) .. "); err=" .. tostring(b.err) end
  if a.rets ~= b.rets then return false, "returns differ: [" .. a.rets
    .. "] vs [" .. b.rets .. "]" end
  if a.prints ~= b.prints then return false, "prints differ" end
  return true
end

---------------------------------------------------------------------------
-- Differential corpus (Lua 5.1-runnable).
---------------------------------------------------------------------------

local corpus = {}
local function add(name, code) corpus[#corpus + 1] = { name = name, code = code } end

add("closures_upvalues", [[
  local function makeCounter(start, step)
    local n = start
    return function() n = n + step return n end,
           function() return n end
  end
  local inc, peek = makeCounter(100, 5)
  local a, b, c = inc(), inc(), peek()
  return a, b, c
]])

add("shadowing", [[
  local x = 1
  local r = {}
  do local x = x + 10 r[1] = x end
  do local x = x + 20 r[2] = x local x = x + 1 r[3] = x end
  r[4] = x
  return r[1], r[2], r[3], r[4]
]])

add("recursion_and_mutual", [[
  local isEven, isOdd
  function isEven(n) if n == 0 then return true else return isOdd(n - 1) end end
  function isOdd(n) if n == 0 then return false else return isEven(n - 1) end end
  local function fib(n) if n < 2 then return n end return fib(n-1) + fib(n-2) end
  return fib(12), isEven(10), isOdd(7)
]])

add("loops_all_kinds", [[
  local s = 0
  for i = 10, 1, -2 do s = s + i end          -- numeric, negative step
  local t = { a = 1, b = 2, c = 3 }
  local keysum = 0
  for k, v in pairs(t) do keysum = keysum + v end
  local w = 0
  while w < 5 do w = w + 1 if w == 3 then break end end
  local r = 0
  repeat r = r + 1 until r >= 4
  return s, keysum, w, r
]])

add("tables_and_metatables", [[
  local Vec = {}
  Vec.__index = Vec
  Vec.__add = function(a, b) return setmetatable({ x = a.x + b.x }, Vec) end
  Vec.__eq = function(a, b) return a.x == b.x end
  Vec.__tostring = function(v) return "Vec(" .. v.x .. ")" end
  local function v(n) return setmetatable({ x = n }, Vec) end
  local sum = v(3) + v(4)
  print(tostring(sum))
  return sum.x, (v(5) == v(5)), (v(5) == v(6))
]])

add("method_calls_oo", [[
  local Stack = {}
  Stack.__index = Stack
  function Stack.new() return setmetatable({ items = {}, n = 0 }, Stack) end
  function Stack:push(v) self.n = self.n + 1 self.items[self.n] = v return self end
  function Stack:pop() local v = self.items[self.n] self.items[self.n] = nil self.n = self.n - 1 return v end
  local st = Stack.new()
  st:push(1):push(2):push(3)
  return st:pop(), st:pop(), st.n
]])

add("strings_ops", [[
  local s = "Hello, " .. "world"
  local upper = s:upper()
  local n, count = s:gsub("o", "0")
  local b1, b2 = string.byte("AB", 1, 2)
  local made = string.char(72, 105)
  local fmt = string.format("%d-%s-%.2f", 42, "x", 3.14159)
  return upper, n, count, b1, b2, made, fmt, #s
]])

add("string_all_bytes_fidelity", [[
  local t = {}
  for i = 0, 255 do t[i + 1] = string.char(i) end
  local blob = table.concat(t)
  -- include tricky literal escapes directly too
  local lit = "tab\there\0null\255\n\r\"quote\\back"
  return blob, #blob, lit, #lit
]])

add("varargs", [[
  local function sum(...)
    local acc = 0
    for _, v in ipairs({...}) do acc = acc + v end
    return acc, select("#", ...)
  end
  local function forward(...) return sum(...) end
  local function first(...) local a = ... return a end
  return sum(1,2,3,4), select(2, forward(10,20,30)), first(7,8,9)
]])

add("multiple_returns_positions", [[
  local function three() return 1, 2, 3 end
  local a, b, c = three()
  local t = { three() }            -- expands
  local t2 = { three(), 99 }       -- truncates first call
  local x = (three())              -- paren truncates to 1
  local function pass(...) return ... end
  return a, b, c, #t, #t2, x, pass(three())
]])

add("eval_order_side_effects", [[
  local log = {}
  local function tag(id, val) log[#log + 1] = id return val end
  local r = tag("a", 1) + tag("b", 2) * tag("c", 3)
  local t = { tag("d", 10), tag("e", 20) }
  tag("f", 0)
  return r, table.concat(log, ""), t[1], t[2]
]])

add("numeric_edge_values", [[
  local a = 0xFF
  local b = 2^10
  local c = -7
  local d = 1000000
  local e = 0
  local f = 3.5
  return a, b, c, d, e, f, a + c, d * 2
]])

add("call_statement_and_assign_targets", [[
  local t = { nested = {} }
  local i = 1
  t.nested[i] = "one"
  t["key"], t.nested.deep = 10, 20
  local function noop() end
  noop()
  return t.nested[1], t.key, t.nested.deep
]])

---------------------------------------------------------------------------
-- Run differential tests.
---------------------------------------------------------------------------

io.write("== differential behavior tests ==\n")
local seeds = { "s1", "alpha", "42" }
for _, item in ipairs(corpus) do
  local baseRes = runSandboxed(item.code)
  check("corpus/" .. item.name .. "/baseline-runs", baseRes.ok,
    baseRes.ok and nil or tostring(baseRes.err))
  if baseRes.ok then
    for _, preset in ipairs(Config.presetNames) do
      for _, seed in ipairs(seeds) do
        local cfg = Config.build(preset, { seed = seed })
        local ok, result = pcall(Pipeline.obfuscate, item.code, cfg)
        if not ok then
          check("corpus/" .. item.name .. "/" .. preset .. "/" .. seed, false,
            "pipeline error: " .. tostring(result))
        else
          local obf = runSandboxed(result.code)
          local same, why = sameBehavior(baseRes, obf)
          check("corpus/" .. item.name .. "/" .. preset .. "/" .. seed, same, why)
        end
      end
    end
  end
end

---------------------------------------------------------------------------
-- Determinism.
---------------------------------------------------------------------------

io.write("== determinism ==\n")
for _, item in ipairs(corpus) do
  local c = Config.build("maximum", { seed = "fixed" })
  local r1 = Pipeline.obfuscate(item.code, c)
  local r2 = Pipeline.obfuscate(item.code, Config.build("maximum", { seed = "fixed" }))
  check("determinism/" .. item.name, r1.code == r2.code, "same seed -> different bytes")
end
do
  local a = Pipeline.obfuscate(corpus[1].code, Config.build("maximum", { seed = "A" }))
  local b = Pipeline.obfuscate(corpus[1].code, Config.build("maximum", { seed = "B" }))
  check("determinism/seed-sensitivity", a.code ~= b.code, "different seeds -> identical bytes")
end

---------------------------------------------------------------------------
-- Unit: string cipher byte-fidelity for every byte value & salt.
---------------------------------------------------------------------------

io.write("== unit: string cipher fidelity ==\n")
do
  local MM, A = 2147483647, 48271
  local function decode(c, s)
    local st, t = s, {}
    for i = 1, #c do
      st = (A * st) % MM
      t[i] = string.char((string.byte(c, i) - st % 256) % 256)
    end
    return table.concat(t)
  end
  local allBytes = {}
  for i = 0, 255 do allBytes[i + 1] = string.char(i) end
  local samples = { "", "a", table.concat(allBytes), "\0\0\0", string.rep("Z", 1000) }
  local okAll = true
  for _, s in ipairs(samples) do
    for _, salt in ipairs({ 1, 2, 123456, MM - 1 }) do
      if decode(stringsPass.encode(s, salt), salt) ~= s then okAll = false end
    end
  end
  check("cipher/roundtrip-all-bytes", okAll, "encode->decode not identity")
end

---------------------------------------------------------------------------
-- Unit: exclusions and global/API preservation.
---------------------------------------------------------------------------

io.write("== unit: exclusions & API preservation ==\n")
do
  local code = [[
    local KeepMe = 7
    local function helper(a) return a * KeepMe end
    return helper(6)
  ]]
  local res = Pipeline.obfuscate(code, Config.build("balanced",
    { seed = "x", rename = { exclude = { KeepMe = true } } }))
  check("exclude/keeps-name", res.code:find("KeepMe", 1, true) ~= nil,
    "excluded name not found verbatim")
  local obf = runSandboxed(res.code)
  check("exclude/behavior", obf.ok and obf.rets == "42",
    "expected 42, got " .. tostring(obf.rets))
end
do
  -- globals (Roblox-style API names) must survive verbatim
  local code = [[
    local function build()
      local part = Instance_new("Part")
      part.Name = "Hi"
      return game, workspace, tostring, part
    end
    return type(build)
  ]]
  local res = Pipeline.obfuscate(code, Config.build("maximum", { seed = "g" }))
  local allThere = true
  for _, g in ipairs({ "Instance_new", "game", "workspace", "tostring", "Name" }) do
    if not res.code:find(g, 1, true) then allThere = false end
  end
  check("globals/preserved", allThere, "a global/field name was altered")
end

---------------------------------------------------------------------------
-- Parser/emitter stability on Luau-only syntax (parse -> emit -> re-parse).
---------------------------------------------------------------------------

io.write("== Luau syntax: parse/emit stability ==\n")
local luau = {
  "local x: number = 1 return x",
  "local function f<T>(a: T, b: {T}): T return a end return f(1, {2})",
  "for i = 1, 3 do if i == 2 then continue end end",
  "local a = 1 a += 2 a *= 3 a ..= 'x' return a",
  "local s = `val={1+1} end` return s",
  "type Pair<A, B> = { first: A, second: B } local p = nil return p",
  "export type T = string | number | nil local y = (1 :: any) return y",
  "local t: { [string]: () -> number } = {} return t",
}
for i, code in ipairs(luau) do
  local ok1, astA = pcall(Parser.parse, code, "luau" .. i)
  if not ok1 then
    check("luau/parse/" .. i, false, tostring(astA))
  else
    local out = Emitter.generate(astA)
    local ok2, astB = pcall(Parser.parse, out, "luau" .. i .. "-reparse")
    check("luau/parse/" .. i, true)
    check("luau/reparse/" .. i, ok2, ok2 and nil or tostring(astB))
    if ok2 then
      -- emitting the reparsed tree must be a fixed point
      local out2 = Emitter.generate(astB)
      check("luau/fixed-point/" .. i, out == out2, "emit not idempotent")
    end
  end
end

---------------------------------------------------------------------------
-- Interpolation lowering semantics (runnable equivalence).
---------------------------------------------------------------------------

io.write("== interpolation lowering ==\n")
do
  -- `a{x}b` must equal "a" .. tostring(x) .. "b"
  local interpSrc = [[ local x, y = 3, "q" return ("v=" .. tostring(x) .. "/" .. tostring(y) .. "!") ]]
  -- obfuscate the explicit-concat form and check equals the documented target
  local expected = runSandboxed(interpSrc)
  -- parse an interpolated source and emit, then run the emitted lowering
  local ast = Parser.parse([[ local x, y = 3, "q" return `v={x}/{y}!` ]], "interp")
  local lowered = "return (function() " .. Emitter.generate(ast) .. " end)()"
  local got = runSandboxed(lowered)
  check("interp/lowering-matches-concat",
    expected.rets:gsub("^|", "") ~= "" and
    runSandboxed("return (function() " .. interpSrc .. " end)()").rets == got.rets,
    "interp lowering != tostring concat; got=" .. tostring(got.rets))
end

---------------------------------------------------------------------------

io.write(string.format("\n==== %d passed, %d failed ====\n", pass, fail))
if fail > 0 then
  io.write("\nFailures:\n")
  for _, f in ipairs(failures) do io.write("  - " .. f .. "\n") end
  os.exit(1)
end
os.exit(0)
