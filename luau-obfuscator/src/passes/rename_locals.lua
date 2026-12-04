-- Pass: scope-aware local renaming.
--
-- Every renameable binding gets a UNIQUE fresh identifier. Uniqueness is
-- the safety guarantee: distinct symbols can never merge, so no reference
-- is captured by the wrong binding and no local shadows a global it did
-- not shadow before. Names are drawn from an avoidance set that already
-- excludes keywords, referenced globals, pinned/kept originals, and the
-- caller's exclusion list.

local Lexer = require("lexer")

local M = {}

-- Identifier generators, all seeded for reproducibility.
local CONFUSE = { "I", "l", "i", "_", "o" }

local function makeGenerator(rng, style)
  if style == "hex" then
    return function()
      return string.format("_0x%x", rng:int(0x10000, 0xffffff))
    end
  elseif style == "min" then
    -- Excel-style: a, b, ... z, aa, ab, ...  (offset by a seeded start)
    local n = rng:int(0, 25)
    return function()
      local i, s = n, ""
      repeat
        s = string.char(97 + (i % 26)) .. s
        i = math.floor(i / 26) - 1
      until i < 0
      n = n + 1
      return s
    end
  else -- "confuse" (default): lookalike identifiers
    return function()
      local len = rng:int(5, 9)
      local parts = { rng:choice({ "I", "l", "_", "o" }) } -- valid leading char
      for _ = 2, len do parts[#parts + 1] = rng:choice(CONFUSE) end
      return table.concat(parts)
    end
  end
end

-- Build the set of names a generated identifier must avoid.
local function buildAvoid(resolver, symbols, excludeSet)
  local avoid = {}
  for kw in pairs(Lexer.KEYWORDS) do avoid[kw] = true end
  -- contextual keywords that are unsafe to reuse as plain identifiers here
  avoid["continue"] = true; avoid["type"] = true; avoid["export"] = true
  for name in pairs(resolver.globals) do avoid[name] = true end
  for _, sym in ipairs(symbols) do
    if sym.pinned or (excludeSet and excludeSet[sym.original]) then
      avoid[sym.original] = true
    end
  end
  if excludeSet then
    for name in pairs(excludeSet) do avoid[name] = true end
  end
  return avoid
end

-- opts: { rng, style, exclude = {name=true,...} }
function M.run(chunk, resolver, opts)
  local symbols = resolver.symbols
  local exclude = opts.exclude or {}
  local avoid = buildAvoid(resolver, symbols, exclude)
  local gen = makeGenerator(opts.rng, opts.style or "confuse")
  local used = {}
  local renamed = 0

  for _, sym in ipairs(symbols) do
    local skip = sym.pinned or exclude[sym.original]
    if not skip then
      local name
      repeat
        name = gen()
      until not avoid[name] and not used[name]
      used[name] = true
      sym.name = name
      sym.renamed = true
      renamed = renamed + 1
    end
  end

  return { renamed = renamed, total = #symbols }
end

M.makeGenerator = makeGenerator
return M
