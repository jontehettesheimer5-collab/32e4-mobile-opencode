-- Deterministic, seedable PRNG (Park-Miller / Lehmer MINSTD).
--
-- Why not math.random: its algorithm and seeding differ across Lua/Luau
-- versions and C libraries, so it cannot give reproducible output. MINSTD
-- uses modulus 2^31-1 and multiplier 48271; the product 48271*2147483646
-- stays under 2^53, so every step is exact in IEEE-754 doubles (the only
-- numeric type in Lua 5.1 and Luau).

local Rng = {}
Rng.__index = Rng

local M = 2147483647 -- 2^31 - 1 (prime)
local A = 48271

-- Mix an arbitrary (possibly string) seed into a valid MINSTD state.
local function mixSeed(seed)
  local h = 2166136261 -- FNV-1a offset basis, folded into 2^31 space
  if type(seed) == "number" then
    seed = string.format("%.17g", seed)
  end
  seed = tostring(seed or "")
  for i = 1, #seed do
    h = (h % 16777619) * 31 + string.byte(seed, i)
    h = h % M
  end
  local state = h % M
  if state == 0 then state = 1 end
  return state
end

function Rng.new(seed)
  local self = setmetatable({}, Rng)
  self.state = mixSeed(seed)
  -- Warm up so low-entropy seeds decorrelate.
  for _ = 1, 8 do self:_step() end
  return self
end

function Rng:_step()
  self.state = (A * self.state) % M
  return self.state
end

-- Float in [0, 1).
function Rng:float()
  return (self:_step() - 1) / (M - 1)
end

-- Integer in [lo, hi] inclusive. With one argument: [0, lo-1].
function Rng:int(lo, hi)
  if hi == nil then
    lo, hi = 0, lo - 1
  end
  if hi < lo then return lo end
  local span = hi - lo + 1
  return lo + (self:_step() % span)
end

-- True with probability p in [0, 1].
function Rng:chance(p)
  return self:float() < p
end

-- Pick one element of a non-empty array.
function Rng:choice(list)
  return list[self:int(1, #list)]
end

-- In-place Fisher-Yates shuffle (returns the list).
function Rng:shuffle(list)
  for i = #list, 2, -1 do
    local j = self:int(1, i)
    list[i], list[j] = list[j], list[i]
  end
  return list
end

return Rng
