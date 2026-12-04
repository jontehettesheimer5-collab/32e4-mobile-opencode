-- Pass: safe constant transformations.
--
-- Integer literals are rewritten as equivalent arithmetic that is EXACT in
-- IEEE-754 doubles (the only numeric type in Luau), so the runtime value
-- is bit-identical. Only integers with |n| < 2^51 are touched, and split
-- operands also stay within that bound, so no sum/difference ever rounds.
-- Floats are left alone (splitting them risks rounding). `true`/`false`
-- can optionally become constant comparisons.

local ast = require("ast")

local M = {}
local LIMIT = 2 ^ 51

local function num(v) return { kind = "Number", value = v } end

-- Build an exact-arithmetic expression equal to integer v.
local function splitInt(v, rng, depth)
  if depth <= 0 or rng:chance(0.35) then return num(v) end
  local form = rng:int(1, 3)
  if form == 1 then
    -- v = (v - a) + a
    local a = rng:int(-100000, 100000)
    return {
      kind = "Binop", op = "+",
      lhs = splitInt(v - a, rng, depth - 1),
      rhs = splitInt(a, rng, depth - 1),
    }
  elseif form == 2 then
    -- v = (v + a) - a
    local a = rng:int(-100000, 100000)
    return {
      kind = "Binop", op = "-",
      lhs = splitInt(v + a, rng, depth - 1),
      rhs = splitInt(a, rng, depth - 1),
    }
  else
    -- v = (v * 1)  ... fold in a neutral multiply occasionally
    return {
      kind = "Binop", op = "+",
      lhs = splitInt(v, rng, depth - 1),
      rhs = num(0),
    }
  end
end

-- opts: { rng, probability = 0.6, depth = 2, booleans = false }
function M.run(chunk, opts)
  local rng = opts.rng
  local prob = opts.probability or 0.6
  local depth = opts.depth or 2
  local count = 0

  local function visit(node)
    ast.eachChild(node, function(child, replace)
      local k = child.kind
      if k == "Number" then
        local v = child.value
        if v == math.floor(v) and math.abs(v) < LIMIT and rng:chance(prob) then
          replace(splitInt(v, rng, depth))
          count = count + 1
        end
      elseif opts.booleans and k == "True" then
        replace({ kind = "Binop", op = "==", lhs = num(1), rhs = num(1) })
        count = count + 1
      elseif opts.booleans and k == "False" then
        replace({ kind = "Binop", op = "==", lhs = num(1), rhs = num(0) })
        count = count + 1
      else
        visit(child)
      end
    end)
  end

  visit(chunk.body)
  return { transformed = count }
end

return M
