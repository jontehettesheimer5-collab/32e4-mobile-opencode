-- Pass: string literal encoding.
--
-- Each string literal is replaced by a call to a small injected decoder
-- that rebuilds the EXACT original bytes at runtime. The cipher is an
-- additive mod-256 keystream from a MINSTD generator seeded by a per-
-- string salt:
--     cipher[i] = (plain[i] + K_i) % 256   (encode, here)
--     plain[i]  = (cipher[i] - K_i) % 256   (decode, at runtime)
-- MINSTD products stay below 2^53, so the keystream is exact integer
-- arithmetic and is byte-identical whether computed in Lua 5.1 (this
-- tool) or in Luau (runtime). No bit32 dependency; bytes are preserved.

local ast = require("ast")

local M = {}
local MM = 2147483647
local A = 48271

local function keyByte(state) return state % 256 end

local function encode(plain, salt)
  local st = salt
  local out = {}
  for i = 1, #plain do
    st = (A * st) % MM
    out[i] = string.char((string.byte(plain, i) + keyByte(st)) % 256)
  end
  return table.concat(out)
end

-- Runtime decoder source. `dec` is the injected local name.
local function decoderSource(dec)
  return "local " .. dec .. " = function(c, s)\n"
    .. "  local st, t, b, ch = s, {}, string.byte, string.char\n"
    .. "  for i = 1, #c do\n"
    .. "    st = (" .. A .. " * st) % " .. MM .. "\n"
    .. "    t[i] = ch((b(c, i) - st % 256) % 256)\n"
    .. "  end\n"
    .. "  return table.concat(t)\n"
    .. "end"
end

-- opts: { rng, allocName, minLen = 1 }
function M.run(chunk, opts)
  local rng = opts.rng
  local minLen = opts.minLen or 1
  local decName = opts.allocName()
  local count = 0

  local function makeCall(value)
    local salt = rng:int(1, MM - 1)
    local cipher = encode(value, salt)
    count = count + 1
    return {
      kind = "Call",
      func = { kind = "Name", name = decName, symbol = nil },
      args = {
        { kind = "Str", value = cipher },
        { kind = "Number", value = salt },
      },
    }
  end

  local function visit(node)
    ast.eachChild(node, function(child, replace)
      if child.kind == "Str" and #child.value >= minLen then
        replace(makeCall(child.value))
      else
        visit(child)
      end
    end)
  end

  visit(chunk.body)

  if count > 0 then
    table.insert(chunk.body.body, 1, { kind = "Raw", text = decoderSource(decName) })
  end
  return { encoded = count, decoder = decName }
end

M.encode = encode
return M
