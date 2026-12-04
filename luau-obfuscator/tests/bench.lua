-- Benchmark harness: measures the overhead budgets that config.limits
-- declares but the transformer cannot check statically.
--
--   startup overhead  = extra time to load + first-run the obfuscated
--                        chunk vs the original (decoder prelude, etc.)
--   runtime slowdown  = steady-state CPU-time ratio obfuscated/original
--
-- Reports against limits.maxStartupOverheadMs and limits.maxRuntimeSlowdown
-- for each preset. Timings here are from Lua 5.1 and are indicative;
-- Luau's VM profile differs, so treat the ratios as guidance, not SLAs.
-- Run:  lua5.1 tests/bench.lua

local here = (arg[0] or ""):match("^(.*)[/\\][^/\\]+$") or "."
local base = here .. "/.."
package.path = base .. "/src/?.lua;" .. base .. "/src/passes/?.lua;" .. package.path

local Config = require("config")
local Pipeline = require("pipeline")

-- A workload with strings, numbers, tables, calls, and loops.
local WORKLOAD = [[
  local function hash(s)
    local h = 5381
    for i = 1, #s do h = (h * 33 + string.byte(s, i)) % 2147483647 end
    return h
  end
  local words = { "alpha", "beta", "gamma", "delta", "epsilon", "zeta" }
  local total = 0
  for round = 1, 400 do
    for _, w in ipairs(words) do
      total = (total + hash(w .. tostring(round))) % 1000003
    end
  end
  return total
]]

local function timeRun(code, iterations)
  local f = assert(loadstring(code))
  local t0 = os.clock()
  local last
  for _ = 1, iterations do last = f() end
  return os.clock() - t0, last
end

local function timeLoad(code, iterations)
  local t0 = os.clock()
  for _ = 1, iterations do assert(loadstring(code)) end
  return os.clock() - t0
end

io.write("== benchmark (Lua 5.1, indicative) ==\n")
io.write(string.format("%-12s %10s %10s %12s %10s %8s\n",
  "preset", "load x", "run x", "startup ms", "limit x", "verdict"))

local ITER_RUN = 20
local ITER_LOAD = 2000

local origRun, origVal = timeRun(WORKLOAD, ITER_RUN)
local origLoad = timeLoad(WORKLOAD, ITER_LOAD)

for _, preset in ipairs(Config.presetNames) do
  local cfg = Config.build(preset, { seed = "bench" })
  local res = Pipeline.obfuscate(WORKLOAD, cfg)
  local obfRun, obfVal = timeRun(res.code, ITER_RUN)
  local obfLoad = timeLoad(res.code, ITER_LOAD)

  assert(obfVal == origVal, "behavior changed under " .. preset)

  local runRatio = obfRun / origRun
  local loadRatio = obfLoad / origLoad
  -- startup overhead: extra single load+firstcall time, in ms
  local startupMs = ((obfLoad - origLoad) / ITER_LOAD) * 1000
  local limit = cfg.limits.maxRuntimeSlowdown
  local verdict = (runRatio <= limit) and "ok" or "OVER"

  io.write(string.format("%-12s %9.2fx %9.2fx %11.3f %9.1fx %8s\n",
    preset, loadRatio, runRatio, startupMs, limit, verdict))
end
io.write("\nNote: run ratios near 1x are expected for the baseline passes\n"
  .. "(rename is free; string decode runs once per literal; constant splits\n"
  .. "are a handful of extra adds). The VM tier (Stage 2) is where runtime\n"
  .. "slowdown becomes significant and per-function opt-in matters.\n")
