-- Luau lexer.
--
-- Produces a flat token stream the parser consumes. String and number
-- literals are decoded to their exact runtime values here so later passes
-- can re-encode them byte-for-byte. `continue`, `type`, and `export` are
-- NOT returned as keywords: Luau treats them contextually, so they arrive
-- as Name tokens and the parser decides their role.

local Lexer = {}
Lexer.__index = Lexer

-- Reserved words that are always keywords in Luau.
local KEYWORDS = {}
for _, w in ipairs({
  "and", "break", "do", "else", "elseif", "end", "false", "for",
  "function", "if", "in", "local", "nil", "not", "or", "repeat",
  "return", "then", "true", "until", "while",
}) do KEYWORDS[w] = true end

local function isDigit(c) return c >= "0" and c <= "9" end
local function isHex(c)
  return (c >= "0" and c <= "9") or (c >= "a" and c <= "f") or (c >= "A" and c <= "F")
end
local function isAlpha(c)
  return (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or c == "_"
end
local function isAlnum(c) return isAlpha(c) or isDigit(c) end

function Lexer.new(src, chunkname)
  return setmetatable({
    src = src,
    chunkname = chunkname or "input",
    pos = 1,
    line = 1,
    n = #src,
  }, Lexer)
end

function Lexer:error(msg, line)
  error(string.format("%s:%d: lex error: %s", self.chunkname, line or self.line, msg), 0)
end

function Lexer:peek(off)
  local i = self.pos + (off or 0)
  if i > self.n then return "" end
  return string.sub(self.src, i, i)
end

function Lexer:advance()
  local c = self:peek()
  self.pos = self.pos + 1
  if c == "\n" then self.line = self.line + 1 end
  return c
end

-- Reads the body of a long bracket `[==[ ... ]==]`. Assumes the opening
-- `[` is at self.pos. Returns the raw inner string, or nil if not a long
-- bracket (so comments can fall back to line-comment handling).
function Lexer:tryLongBracket()
  local save = self.pos
  if self:peek() ~= "[" then return nil end
  local level = 0
  local i = self.pos + 1
  while string.sub(self.src, i, i) == "=" do level = level + 1; i = i + 1 end
  if string.sub(self.src, i, i) ~= "[" then
    self.pos = save
    return nil
  end
  -- Consume opening.
  self.pos = i + 1
  -- A newline immediately after the opening bracket is skipped.
  if self:peek() == "\r" then self:advance() end
  if self:peek() == "\n" then self:advance() end
  local close = "]" .. string.rep("=", level) .. "]"
  local startPos = self.pos
  local found = string.find(self.src, close, self.pos, true)
  if not found then self:error("unfinished long bracket") end
  local body = string.sub(self.src, startPos, found - 1)
  -- Advance line counter across the body and closer.
  for _ = startPos, found + #close - 1 do self:advance() end
  return body
end

function Lexer:skipTrivia()
  while true do
    local c = self:peek()
    if c == " " or c == "\t" or c == "\r" or c == "\n" or c == "\v" or c == "\f" then
      self:advance()
    elseif c == "-" and self:peek(1) == "-" then
      self:advance(); self:advance()
      if self:peek() == "[" then
        local body = self:tryLongBracket()
        if body ~= nil then
          -- block comment consumed
        else
          -- line comment
          while self:peek() ~= "" and self:peek() ~= "\n" do self:advance() end
        end
      else
        while self:peek() ~= "" and self:peek() ~= "\n" do self:advance() end
      end
    else
      break
    end
  end
end

local ESCAPES = {
  a = "\a", b = "\b", f = "\f", n = "\n", r = "\r",
  t = "\t", v = "\v", ["\\"] = "\\", ['"'] = '"', ["'"] = "'",
}

-- Encode a Unicode code point as UTF-8 bytes (Luau \u{...}).
local function utf8encode(cp)
  if cp < 0x80 then
    return string.char(cp)
  elseif cp < 0x800 then
    return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + (cp % 0x40))
  elseif cp < 0x10000 then
    return string.char(
      0xE0 + math.floor(cp / 0x1000),
      0x80 + (math.floor(cp / 0x40) % 0x40),
      0x80 + (cp % 0x40))
  else
    return string.char(
      0xF0 + math.floor(cp / 0x40000),
      0x80 + (math.floor(cp / 0x1000) % 0x40),
      0x80 + (math.floor(cp / 0x40) % 0x40),
      0x80 + (cp % 0x40))
  end
end

function Lexer:readQuoted(quote)
  local startLine = self.line
  self:advance() -- opening quote
  local buf = {}
  while true do
    local c = self:peek()
    if c == "" or c == "\n" then self:error("unfinished string", startLine) end
    if c == quote then self:advance(); break end
    if c == "\\" then
      self:advance()
      local e = self:peek()
      if ESCAPES[e] then
        buf[#buf + 1] = ESCAPES[e]; self:advance()
      elseif e == "\n" then
        buf[#buf + 1] = "\n"; self:advance()
      elseif e == "\r" then
        self:advance(); if self:peek() == "\n" then self:advance() end
        buf[#buf + 1] = "\n"
      elseif e == "x" then
        self:advance()
        local h = ""
        for _ = 1, 2 do
          if not isHex(self:peek()) then self:error("hexadecimal digit expected") end
          h = h .. self:advance()
        end
        buf[#buf + 1] = string.char(tonumber(h, 16))
      elseif e == "z" then
        self:advance()
        while true do
          local w = self:peek()
          if w == " " or w == "\t" or w == "\r" or w == "\n" or w == "\v" or w == "\f" then
            self:advance()
          else break end
        end
      elseif e == "u" then
        self:advance()
        if self:peek() ~= "{" then self:error("missing '{' in \\u{xxxx}") end
        self:advance()
        local h = ""
        while isHex(self:peek()) do h = h .. self:advance() end
        if self:peek() ~= "}" then self:error("missing '}' in \\u{xxxx}") end
        self:advance()
        if h == "" then self:error("empty unicode escape") end
        buf[#buf + 1] = utf8encode(tonumber(h, 16))
      elseif isDigit(e) then
        local d = ""
        for _ = 1, 3 do
          if not isDigit(self:peek()) then break end
          d = d .. self:advance()
        end
        local v = tonumber(d)
        if v > 255 then self:error("decimal escape too large") end
        buf[#buf + 1] = string.char(v)
      else
        self:error("invalid escape sequence '\\" .. e .. "'")
      end
    else
      buf[#buf + 1] = self:advance()
    end
  end
  return table.concat(buf)
end

-- Reads a backtick interpolated string into a list of parts:
--   { {kind="str", value=<bytes>}, {kind="expr", source=<raw lua>}, ... }
-- Expression parts keep their raw source; the parser re-lexes them.
function Lexer:readInterp()
  local startLine = self.line
  self:advance() -- opening backtick
  local parts = {}
  local lit = {}
  local function flush()
    parts[#parts + 1] = { kind = "str", value = table.concat(lit) }
    lit = {}
  end
  while true do
    local c = self:peek()
    if c == "" then self:error("unfinished interpolated string", startLine) end
    if c == "`" then self:advance(); break end
    if c == "\\" then
      self:advance()
      local e = self:peek()
      if e == "`" or e == "{" or e == "}" or e == "\\" then
        lit[#lit + 1] = self:advance()
      elseif ESCAPES[e] then
        lit[#lit + 1] = ESCAPES[e]; self:advance()
      elseif e == "n" then lit[#lit+1]="\n"; self:advance()
      elseif e == "t" then lit[#lit+1]="\t"; self:advance()
      else
        lit[#lit + 1] = "\\"
      end
    elseif c == "{" then
      flush()
      self:advance()
      -- Capture a balanced-brace expression source.
      local depth = 1
      local exprBuf = {}
      while depth > 0 do
        local d = self:peek()
        if d == "" then self:error("unfinished interpolation expression", startLine) end
        if d == "{" then depth = depth + 1
        elseif d == "}" then depth = depth - 1; if depth == 0 then self:advance(); break end
        end
        exprBuf[#exprBuf + 1] = self:advance()
      end
      parts[#parts + 1] = { kind = "expr", source = table.concat(exprBuf) }
    else
      lit[#lit + 1] = self:advance()
    end
  end
  flush()
  return parts
end

function Lexer:readNumber()
  local startLine = self.line
  local start = self.pos
  local c = self:peek()
  local value
  if c == "0" and (self:peek(1) == "x" or self:peek(1) == "X") then
    self:advance(); self:advance()
    local digits = {}
    while isHex(self:peek()) or self:peek() == "_" do
      local d = self:advance(); if d ~= "_" then digits[#digits + 1] = d end
    end
    -- hex float (p-exponent) support
    local frac, exp = nil, nil
    if self:peek() == "." then
      self:advance(); frac = {}
      while isHex(self:peek()) or self:peek() == "_" do
        local d = self:advance(); if d ~= "_" then frac[#frac + 1] = d end
      end
    end
    if self:peek() == "p" or self:peek() == "P" then
      self:advance(); exp = {}
      if self:peek() == "+" or self:peek() == "-" then exp[#exp + 1] = self:advance() end
      while isDigit(self:peek()) do exp[#exp + 1] = self:advance() end
    end
    if frac or exp then
      local mant = tonumber(table.concat(digits), 16) or 0
      if frac then
        local f = table.concat(frac)
        for i = 1, #f do mant = mant + tonumber(f:sub(i, i), 16) / (16 ^ i) end
      end
      local e = exp and tonumber(table.concat(exp)) or 0
      value = mant * (2 ^ e)
    else
      value = tonumber(table.concat(digits), 16)
    end
  elseif c == "0" and (self:peek(1) == "b" or self:peek(1) == "B") then
    self:advance(); self:advance()
    local bits = {}
    while self:peek() == "0" or self:peek() == "1" or self:peek() == "_" do
      local d = self:advance(); if d ~= "_" then bits[#bits + 1] = d end
    end
    value = 0
    for _, b in ipairs(bits) do value = value * 2 + (b == "1" and 1 or 0) end
  else
    local digits = {}
    while isDigit(self:peek()) or self:peek() == "_" do
      local d = self:advance(); if d ~= "_" then digits[#digits + 1] = d end
    end
    if self:peek() == "." then
      digits[#digits + 1] = self:advance()
      while isDigit(self:peek()) or self:peek() == "_" do
        local d = self:advance(); if d ~= "_" then digits[#digits + 1] = d end
      end
    end
    if self:peek() == "e" or self:peek() == "E" then
      digits[#digits + 1] = self:advance()
      if self:peek() == "+" or self:peek() == "-" then digits[#digits + 1] = self:advance() end
      while isDigit(self:peek()) do digits[#digits + 1] = self:advance() end
    end
    value = tonumber(table.concat(digits))
  end
  if value == nil then self:error("malformed number", startLine) end
  return value, string.sub(self.src, start, self.pos - 1)
end

-- Multi-character operators, longest first.
local OPS3 = { ["..."] = true, ["..="] = true }
local OPS2 = {
  ["=="] = true, ["~="] = true, ["<="] = true, [">="] = true,
  [".."] = true, ["::"] = true, ["->"] = true,
  ["+="] = true, ["-="] = true, ["*="] = true, ["/="] = true,
  ["%="] = true, ["^="] = true,
}

function Lexer:next()
  self:skipTrivia()
  local line = self.line
  local c = self:peek()
  if c == "" then return { type = "eof", line = line } end

  if isAlpha(c) then
    local start = self.pos
    while isAlnum(self:peek()) do self:advance() end
    local word = string.sub(self.src, start, self.pos - 1)
    if KEYWORDS[word] then
      return { type = word, value = word, line = line }
    end
    return { type = "Name", value = word, line = line }
  end

  if isDigit(c) or (c == "." and isDigit(self:peek(1))) then
    local value, raw = self:readNumber()
    return { type = "Number", value = value, raw = raw, line = line }
  end

  if c == '"' or c == "'" then
    local value = self:readQuoted(c)
    return { type = "String", value = value, quote = c, line = line }
  end

  if c == "[" and (self:peek(1) == "[" or self:peek(1) == "=") then
    local body = self:tryLongBracket()
    if body ~= nil then
      return { type = "String", value = body, long = true, line = line }
    end
  end

  if c == "`" then
    local parts = self:readInterp()
    return { type = "InterpString", parts = parts, line = line }
  end

  -- operators / punctuation
  local three = string.sub(self.src, self.pos, self.pos + 2)
  if OPS3[three] then
    self:advance(); self:advance(); self:advance()
    return { type = three, line = line }
  end
  local two = string.sub(self.src, self.pos, self.pos + 1)
  if OPS2[two] then
    self:advance(); self:advance()
    return { type = two, line = line }
  end
  self:advance()
  return { type = c, line = line }
end

-- Tokenize the whole source into an array ending with an eof token.
function Lexer:tokenize()
  local toks = {}
  while true do
    local t = self:next()
    toks[#toks + 1] = t
    if t.type == "eof" then break end
  end
  return toks
end

Lexer.KEYWORDS = KEYWORDS
return Lexer
