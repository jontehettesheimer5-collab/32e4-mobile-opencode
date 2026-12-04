-- Minimal JSON encoder (enough for symbol maps and stats).
-- Arrays vs objects: a table with a non-zero length (#t > 0) and no extra
-- string keys is encoded as an array; otherwise as an object.

local json = {}

local function escape(s)
  return (s:gsub('[%z\1-\31\\"]', function(c)
    local special = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n",
      ["\r"] = "\\r", ["\t"] = "\\t", ["\b"] = "\\b", ["\f"] = "\\f" }
    return special[c] or string.format("\\u%04x", string.byte(c))
  end))
end

local function isArray(t)
  local n = 0
  for k in pairs(t) do
    if type(k) ~= "number" then return false end
    n = n + 1
  end
  return n == #t
end

local function enc(v, indent, cur)
  local tv = type(v)
  if tv == "nil" then return "null" end
  if tv == "boolean" then return v and "true" or "false" end
  if tv == "number" then
    if v ~= v or v == math.huge or v == -math.huge then return "null" end
    if v == math.floor(v) and math.abs(v) < 2 ^ 53 then
      return string.format("%d", v)
    end
    return string.format("%.17g", v)
  end
  if tv == "string" then return '"' .. escape(v) .. '"' end
  if tv == "table" then
    local nl = indent and ("\n" .. string.rep("  ", cur + 1)) or ""
    local nlEnd = indent and ("\n" .. string.rep("  ", cur)) or ""
    local sep = indent and "," or ","
    if isArray(v) then
      if #v == 0 then return "[]" end
      local parts = {}
      for i = 1, #v do parts[i] = enc(v[i], indent, cur + 1) end
      return "[" .. nl .. table.concat(parts, sep .. nl) .. nlEnd .. "]"
    else
      local keys = {}
      for k in pairs(v) do keys[#keys + 1] = tostring(k) end
      table.sort(keys)
      if #keys == 0 then return "{}" end
      local parts = {}
      for _, k in ipairs(keys) do
        parts[#parts + 1] = '"' .. escape(k) .. '": ' .. enc(v[k], indent, cur + 1)
      end
      return "{" .. nl .. table.concat(parts, sep .. nl) .. nlEnd .. "}"
    end
  end
  error("json: cannot encode " .. tv)
end

function json.encode(v, pretty)
  return enc(v, pretty and true or nil, 0)
end

return json
