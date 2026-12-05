-- AST -> Luau source emitter.
--
-- Emits binding names through their Symbol (so renaming is transparent),
-- parenthesises only where precedence/associativity require it, and writes
-- string literals byte-for-byte via decimal escapes. Type nodes were
-- erased at parse time, so none appear here.

local ast = require("ast")

local Emitter = {}
Emitter.__index = Emitter

-- Single-precedence table + associativity for emission.
local PREC = {
  ["or"] = 1, ["and"] = 2,
  ["<"] = 3, [">"] = 3, ["<="] = 3, [">="] = 3, ["~="] = 3, ["=="] = 3,
  [".."] = 4,
  ["+"] = 5, ["-"] = 5,
  ["*"] = 6, ["/"] = 6, ["%"] = 6,
  ["^"] = 8,
}
local ASSOC = { [".."] = "right", ["^"] = "right" }
local UNARY_PREC = 7
local ATOM = 100

local KEYWORD_UNOP = { ["not"] = true }

-- A printable ASCII byte that needs no escaping inside a "..." literal.
local function plainByte(b)
  return b >= 32 and b <= 126 and b ~= 34 and b ~= 92
end

function Emitter.encodeString(s)
  local out = { '"' }
  for i = 1, #s do
    local b = string.byte(s, i)
    if plainByte(b) then
      out[#out + 1] = string.char(b)
    elseif b == 34 then out[#out + 1] = '\\"'
    elseif b == 92 then out[#out + 1] = "\\\\"
    elseif b == 10 then out[#out + 1] = "\\n"
    elseif b == 13 then out[#out + 1] = "\\r"
    elseif b == 9 then out[#out + 1] = "\\t"
    else out[#out + 1] = string.format("\\%03d", b) end
  end
  out[#out + 1] = '"'
  return table.concat(out)
end

local function numLiteral(v)
  if v ~= v then return "(0/0)", ATOM end
  if v == math.huge then return "1e9999", ATOM end
  if v == -math.huge then return "(-1e9999)", ATOM end
  local neg = v < 0
  local a = neg and -v or v
  local s
  if a == math.floor(a) and a < 2 ^ 53 then
    -- %.0f, not %d: fengari (Lua 5.3+) rejects a float-subtype arg with
    -- "no integer representation"; %.0f accepts any float and is byte-identical here.
    s = string.format("%.0f", a)
  else
    s = string.format("%.17g", a)
    for p = 1, 16 do
      local cand = string.format("%." .. p .. "g", a)
      if tonumber(cand) == a then s = cand; break end
    end
  end
  if neg then return "-" .. s, UNARY_PREC end
  return s, ATOM
end

-- Format a number as a Luau numeral that round-trips exactly (single string).
function Emitter.encodeNumber(v)
  local s = numLiteral(v)
  return s
end

function Emitter.new()
  return setmetatable({ buf = {}, indent = 0 }, Emitter)
end

function Emitter:w(s) self.buf[#self.buf + 1] = s end
function Emitter:nl()
  self.buf[#self.buf + 1] = "\n" .. string.rep("  ", self.indent)
end

---------------------------------------------------------------------------
-- Expressions. Each returns (string, precedence).
---------------------------------------------------------------------------

function Emitter:expr(node)
  local k = node.kind
  if k == "Nil" then return "nil", ATOM end
  if k == "True" then return "true", ATOM end
  if k == "False" then return "false", ATOM end
  if k == "Vararg" then return "...", ATOM end
  if k == "Number" then return numLiteral(node.value) end
  if k == "Str" then return Emitter.encodeString(node.value), ATOM end
  if k == "Name" then return ast.nameOf(node.symbol, node.name), ATOM end
  if k == "Paren" then
    local s = self:expr(node.expr)
    return "(" .. s .. ")", ATOM
  end
  if k == "Field" then
    return self:operand(node.obj, ATOM, false) .. "." .. node.name, ATOM
  end
  if k == "Index" then
    return self:operand(node.obj, ATOM, false) .. "[" .. self:expr(node.index) .. "]", ATOM
  end
  if k == "Call" then
    return self:operand(node.func, ATOM, false) .. "(" .. self:argList(node.args) .. ")", ATOM
  end
  if k == "MethodCall" then
    return self:operand(node.obj, ATOM, false) .. ":" .. node.method
      .. "(" .. self:argList(node.args) .. ")", ATOM
  end
  if k == "Function" then
    return self:funcExpr(node), ATOM
  end
  if k == "Table" then
    return self:table(node), ATOM
  end
  if k == "InterpString" then
    return self:interp(node)
  end
  if k == "Unop" then
    local inner = self:operand(node.operand, UNARY_PREC, false)
    local sep = KEYWORD_UNOP[node.op] and " " or ""
    return node.op .. sep .. inner, UNARY_PREC
  end
  if k == "Binop" then
    local p = PREC[node.op]
    local assoc = ASSOC[node.op] or "left"
    local l = self:operand(node.lhs, p, assoc == "right")
    local r = self:operand(node.rhs, p, assoc == "left")
    return l .. " " .. node.op .. " " .. r, p
  end
  error("emit: unknown expr kind " .. tostring(k))
end

-- Emit `node` as an operand requiring precedence `parentPrec`; wrap in
-- parens when the child binds looser, or equal and on the associativity-
-- breaking side (`wrapEqual`).
function Emitter:operand(node, parentPrec, wrapEqual)
  local s, p = self:expr(node)
  if p < parentPrec or (p == parentPrec and wrapEqual) then
    return "(" .. s .. ")"
  end
  return s
end

function Emitter:argList(args)
  local parts = {}
  for i, a in ipairs(args) do parts[i] = (self:expr(a)) end
  return table.concat(parts, ", ")
end

function Emitter:interp(node)
  local terms = {}
  for _, p in ipairs(node.parts) do
    if p.kind == "str" then
      if #p.value > 0 then terms[#terms + 1] = Emitter.encodeString(p.value) end
    else
      terms[#terms + 1] = "tostring(" .. self:expr(p.expr) .. ")"
    end
  end
  if #terms == 0 then return '""', ATOM end
  if #terms == 1 then
    -- single literal -> a plain string (ATOM); single expr -> tostring(...) (ATOM)
    return terms[1], ATOM
  end
  return table.concat(terms, " .. "), PREC[".."]
end

function Emitter:table(node)
  if #node.fields == 0 then return "{}" end
  local parts = {}
  for _, f in ipairs(node.fields) do
    if f.type == "item" then
      parts[#parts + 1] = (self:expr(f.value))
    elseif f.type == "named" then
      parts[#parts + 1] = f.key .. " = " .. (self:expr(f.value))
    else
      parts[#parts + 1] = "[" .. self:expr(f.key) .. "] = " .. (self:expr(f.value))
    end
  end
  return "{ " .. table.concat(parts, ", ") .. " }"
end

function Emitter:paramList(node)
  local names = {}
  -- A method's leading `self` is implied by the `:` in the declaration and
  -- must not appear in the printed parameter list.
  local startIdx = node.implicitSelf and 2 or 1
  for i = startIdx, #node.params do
    local sym = node.paramSymbols and node.paramSymbols[i]
    names[#names + 1] = ast.nameOf(sym, node.params[i])
  end
  if node.isVararg then names[#names + 1] = "..." end
  return table.concat(names, ", ")
end

function Emitter:funcExpr(node)
  local out = { "function(" .. self:paramList(node) .. ")" }
  self.indent = self.indent + 1
  local body = self:block(node.body)
  self.indent = self.indent - 1
  if body ~= "" then
    return out[1] .. "\n" .. string.rep("  ", self.indent + 1) .. body
      .. "\n" .. string.rep("  ", self.indent) .. "end"
  end
  return out[1] .. " end"
end

---------------------------------------------------------------------------
-- Statements.
---------------------------------------------------------------------------

local function declNames(names, symbols)
  local out = {}
  for i, n in ipairs(names) do
    out[i] = ast.nameOf(symbols and symbols[i], n)
  end
  return table.concat(out, ", ")
end

function Emitter:stat(node)
  local k = node.kind
  if k == "LocalAssign" then
    local s = "local " .. declNames(node.names, node.symbols)
    if node.exprs and #node.exprs > 0 then
      s = s .. " = " .. self:argList(node.exprs)
    end
    return s
  elseif k == "LocalFunction" then
    local name = ast.nameOf(node.symbol, node.name)
    local fx = self:funcExpr(node.func)
    -- rewrite leading "function(" -> "function name("
    return "local function " .. name .. fx:sub(#"function" + 1)
  elseif k == "FunctionDecl" then
    local target = (self:expr(node.target))
    if node.isMethod then target = target .. ":" .. node.methodName end
    local fx = self:funcExpr(node.func)
    return "function " .. target .. fx:sub(#"function" + 1)
  elseif k == "Assign" then
    local tg = {}
    for i, t in ipairs(node.targets) do tg[i] = (self:expr(t)) end
    return table.concat(tg, ", ") .. " = " .. self:argList(node.exprs)
  elseif k == "CompoundAssign" then
    return (self:expr(node.target)) .. " " .. node.op .. "= " .. (self:expr(node.expr))
  elseif k == "CallStat" then
    return (self:expr(node.call))
  elseif k == "Do" then
    return "do" .. self:indentedBlock(node.body) .. "end"
  elseif k == "While" then
    return "while " .. (self:expr(node.cond)) .. " do"
      .. self:indentedBlock(node.body) .. "end"
  elseif k == "Repeat" then
    return "repeat" .. self:indentedBlock(node.body)
      .. "until " .. (self:expr(node.cond))
  elseif k == "If" then
    local out = {}
    for i, c in ipairs(node.clauses) do
      out[#out + 1] = (i == 1 and "if " or "elseif ")
        .. (self:expr(c.cond)) .. " then" .. self:indentedBlock(c.body)
    end
    if node.elseBody then
      out[#out + 1] = "else" .. self:indentedBlock(node.elseBody)
    end
    return table.concat(out) .. "end"
  elseif k == "NumericFor" then
    local hdr = "for " .. ast.nameOf(node.varSymbol, node.var) .. " = "
      .. (self:expr(node.start)) .. ", " .. (self:expr(node.limit))
    if node.step then hdr = hdr .. ", " .. (self:expr(node.step)) end
    return hdr .. " do" .. self:indentedBlock(node.body) .. "end"
  elseif k == "GenericFor" then
    return "for " .. declNames(node.names, node.symbols) .. " in "
      .. self:argList(node.exprs) .. " do" .. self:indentedBlock(node.body) .. "end"
  elseif k == "Return" then
    if #node.exprs == 0 then return "return" end
    return "return " .. self:argList(node.exprs)
  elseif k == "Break" then
    return "break"
  elseif k == "Continue" then
    return "continue"
  elseif k == "TypeAlias" then
    return nil -- erased
  elseif k == "Raw" then
    return node.text
  end
  error("emit: unknown stat kind " .. tostring(k))
end

-- Emit a block's statements joined at the current indent (no leading/
-- trailing newline).
function Emitter:block(block)
  local lines = {}
  for _, s in ipairs(block.body) do
    local txt = self:stat(s)
    if txt ~= nil then lines[#lines + 1] = txt end
  end
  return table.concat(lines, "\n" .. string.rep("  ", self.indent))
end

-- Emit a nested block with one deeper indent, surrounded by newlines.
function Emitter:indentedBlock(block)
  self.indent = self.indent + 1
  local body = self:block(block)
  self.indent = self.indent - 1
  if body == "" then return "\n" .. string.rep("  ", self.indent) end
  return "\n" .. string.rep("  ", self.indent + 1) .. body
    .. "\n" .. string.rep("  ", self.indent)
end

-- Public: emit a whole chunk.
function Emitter.generate(chunk)
  local e = Emitter.new()
  return e:block(chunk.body)
end

return Emitter
