-- Obfuscation pipeline: source -> transformed source + symbol map + stats.
--
-- Pass order matters:
--   1. parse + resolve (scope facts)
--   2. rename locals        (assigns every binding a unique name)
--   3. constant transforms  (before strings, so injected salt literals are
--                            not themselves rewritten)
--   4. string encoding      (injects the decoder prelude)
--   5. control-flow / VM    (Stage 2, off by default)
--   6. emit + enforce size limit

local Parser = require("parser")
local Resolver = require("scope")
local Emitter = require("emitter")
local Rng = require("rng")
local Lexer = require("lexer")
local renamePass = require("rename_locals")
local stringsPass = require("encode_strings")
local numbersPass = require("numbers")
local controlflowPass = require("controlflow")
local virtualizePass = require("virtualize")

local Pipeline = {}

-- Derive a sub-seed so each pass has an independent but reproducible stream.
local function subRng(seed, tag) return Rng.new(tostring(seed) .. "::" .. tag) end

-- Names a freshly-injected identifier must avoid: keywords, contextual
-- keywords, every referenced global, and every binding name in the program.
local function buildAvoid(resolver)
  local avoid = {}
  for kw in pairs(Lexer.KEYWORDS) do avoid[kw] = true end
  avoid.continue = true; avoid.type = true; avoid.export = true
  for g in pairs(resolver.globals) do avoid[g] = true end
  for _, sym in ipairs(resolver.symbols) do avoid[sym.name] = true end
  return avoid
end

local function makeAllocator(rng, avoid)
  local gen = renamePass.makeGenerator(rng, "confuse")
  local used = {}
  return function()
    local n
    repeat n = gen() until not avoid[n] and not used[n]
    used[n] = true
    avoid[n] = true
    return n
  end
end

-- Build a private symbol map: new name -> { original, kind }.
local function buildSymbolMap(resolver)
  local map = {}
  for _, sym in ipairs(resolver.symbols) do
    if sym.renamed then
      map[sym.name] = { original = sym.original, kind = sym.kind,
        captured = sym.captured or false }
    end
  end
  return map
end

function Pipeline.obfuscate(source, cfg)
  local stats = { passes = {} }
  local inputBytes = #source

  local chunk = Parser.parse(source, cfg.chunkname or "input")
  local resolver = Resolver.run(chunk)
  stats.globals = #resolver.globalList
  stats.bindings = #resolver.symbols

  if cfg.rename and cfg.rename.enabled then
    stats.passes.rename = renamePass.run(chunk, resolver, {
      rng = subRng(cfg.seed, "rename"),
      style = cfg.rename.style,
      exclude = cfg.rename.exclude or {},
    })
  end

  -- Allocator built AFTER rename so injected names dodge final local names.
  local avoid = buildAvoid(resolver)
  local allocName = makeAllocator(subRng(cfg.seed, "alloc"), avoid)

  if cfg.numbers and cfg.numbers.enabled then
    stats.passes.numbers = numbersPass.run(chunk, {
      rng = subRng(cfg.seed, "numbers"),
      probability = cfg.numbers.probability,
      depth = cfg.numbers.depth,
      booleans = cfg.numbers.booleans,
    })
  end

  if cfg.controlflow and cfg.controlflow.enabled then
    stats.passes.controlflow = controlflowPass.run(chunk, {
      rng = subRng(cfg.seed, "cflow"),
      allocName = allocName,
      probability = cfg.controlflow.probability,
    })
  end

  if cfg.virtualize and cfg.virtualize.enabled then
    stats.passes.virtualize = virtualizePass.run(chunk, resolver, {
      rng = subRng(cfg.seed, "vm"),
      allocName = allocName,
      functions = cfg.virtualize.functions or {},
    })
  end

  if cfg.strings and cfg.strings.enabled then
    stats.passes.strings = stringsPass.run(chunk, {
      rng = subRng(cfg.seed, "strings"),
      allocName = allocName,
      minLen = cfg.strings.minLen,
    })
  end

  local code = Emitter.generate(chunk)

  stats.inputBytes = inputBytes
  stats.outputBytes = #code
  stats.sizeFactor = inputBytes > 0 and (#code / inputBytes) or 0

  local limit = cfg.limits and cfg.limits.maxSizeFactor
  if limit and stats.sizeFactor > limit then
    error(string.format(
      "output size factor %.2fx exceeds limit %.2fx (in=%d out=%d bytes); "
      .. "raise limits.maxSizeFactor or use a lighter preset",
      stats.sizeFactor, limit, inputBytes, #code), 0)
  end

  return {
    code = code,
    symbolMap = buildSymbolMap(resolver),
    stats = stats,
    seed = cfg.seed,
    preset = cfg.preset,
  }
end

return Pipeline
