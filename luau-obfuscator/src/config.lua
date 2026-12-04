-- Configuration schema and presets.
--
-- Three presets trade protection against readability, startup cost, and
-- runtime cost. `limits` are enforced where measurable (output size) or
-- checked by the benchmark harness (startup / runtime), never silently
-- ignored.

local Config = {}

local function deepcopy(t)
  if type(t) ~= "table" then return t end
  local r = {}
  for k, v in pairs(t) do r[k] = deepcopy(v) end
  return r
end

-- Baseline (features implemented and verified in this stage).
local BASE = {
  seed = "default",
  chunkname = "input",
  rename = { enabled = true, style = "confuse", exclude = {} },
  strings = { enabled = true, minLen = 1 },
  numbers = { enabled = true, probability = 0.6, depth = 2, booleans = false },
  -- Stage 2 passes (present but OFF by default; see README "Planned").
  controlflow = { enabled = false, probability = 0.5 },
  virtualize = { enabled = false, functions = {} },
  limits = {
    -- Hard: fail if output exceeds this multiple of input bytes.
    maxSizeFactor = 10.0,
    -- Advisory budgets checked by tests/bench.lua, not the transformer.
    maxStartupOverheadMs = 50,
    maxRuntimeSlowdown = 3.0,
  },
}

local PRESETS = {
  development = {
    rename = { enabled = true, style = "min", exclude = {} },
    strings = { enabled = false },
    numbers = { enabled = false },
    controlflow = { enabled = false },
    virtualize = { enabled = false },
    limits = { maxSizeFactor = 3.0, maxRuntimeSlowdown = 1.2 },
  },
  balanced = {
    rename = { enabled = true, style = "confuse", exclude = {} },
    strings = { enabled = true, minLen = 2 },
    numbers = { enabled = true, probability = 0.5, depth = 2, booleans = false },
    controlflow = { enabled = false },
    virtualize = { enabled = false },
    limits = { maxSizeFactor = 8.0, maxRuntimeSlowdown = 2.0 },
  },
  maximum = {
    rename = { enabled = true, style = "confuse", exclude = {} },
    strings = { enabled = true, minLen = 1 },
    numbers = { enabled = true, probability = 0.9, depth = 3, booleans = true },
    -- controlflow / virtualize are Stage 2; opt in explicitly once stable.
    controlflow = { enabled = false, probability = 0.6 },
    virtualize = { enabled = false, functions = {} },
    limits = { maxSizeFactor = 15.0, maxRuntimeSlowdown = 5.0 },
  },
}

Config.presetNames = { "development", "balanced", "maximum" }

local function merge(dst, src)
  for k, v in pairs(src) do
    if type(v) == "table" and type(dst[k]) == "table" then
      merge(dst[k], v)
    else
      dst[k] = v
    end
  end
  return dst
end

-- Build a full config from a preset name plus optional overrides.
function Config.build(presetName, overrides)
  presetName = presetName or "balanced"
  local preset = PRESETS[presetName]
  if not preset then
    error("unknown preset '" .. tostring(presetName)
      .. "' (expected development|balanced|maximum)", 0)
  end
  local cfg = deepcopy(BASE)
  merge(cfg, deepcopy(preset))
  cfg.preset = presetName
  if overrides then merge(cfg, deepcopy(overrides)) end
  return cfg
end

Config.PRESETS = PRESETS
return Config
