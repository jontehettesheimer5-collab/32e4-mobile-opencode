-- Luau recursive-descent parser: token stream -> AST.
--
-- Type annotations, generics, `::` assertions, and `->` function types are
-- parsed structurally and then ERASED (they carry no runtime meaning in
-- Luau; the engine ignores them). Erasing rather than ignoring means a
-- misplaced type is a real parse error, not silent corruption.

local Lexer = require("lexer")

local Parser = {}
Parser.__index = Parser

-- Binary operator precedence: {left, right}. Right-associative ops (`..`,
-- `^`) have right < left so equal-precedence chains fold correctly.
local BINPRI = {
  ["or"] = { 1, 1 }, ["and"] = { 2, 2 },
  ["<"] = { 3, 3 }, [">"] = { 3, 3 }, ["<="] = { 3, 3 },
  [">="] = { 3, 3 }, ["~="] = { 3, 3 }, ["=="] = { 3, 3 },
  [".."] = { 5, 4 },
  ["+"] = { 6, 6 }, ["-"] = { 6, 6 },
  ["*"] = { 7, 7 }, ["/"] = { 7, 7 }, ["%"] = { 7, 7 },
  ["^"] = { 10, 9 },
}
local UNARY_PRI = 8
local UNOPS = { ["not"] = true, ["-"] = true, ["#"] = true }

local COMPOUND = {
  ["+="] = "+", ["-="] = "-", ["*="] = "*", ["/="] = "/",
  ["%="] = "%", ["^="] = "^", ["..="] = "..",
}

-- Tokens that, following a `continue`/`type` Name, prove it is really an
-- expression/assignment statement rather than the contextual keyword.
local EXPR_FOLLOW = {}
for _, t in ipairs({
  "(", "{", "[", ".", ":", "=", ",", "::", "String", "InterpString",
  "+=", "-=", "*=", "/=", "%=", "^=", "..=",
}) do EXPR_FOLLOW[t] = true end

function Parser.new(tokens, chunkname)
  return setmetatable({
    toks = tokens,
    pos = 1,
    chunkname = chunkname or "input",
  }, Parser)
end

function Parser:cur() return self.toks[self.pos] end
function Parser:la(n) return self.toks[self.pos + (n or 1)] end

function Parser:error(msg, tok)
  tok = tok or self:cur()
  error(string.format("%s:%d: parse error: %s (near '%s')",
    self.chunkname, tok.line or 0, msg, tok.value or tok.type), 0)
end

function Parser:check(t) return self:cur().type == t end

function Parser:accept(t)
  if self:cur().type == t then
    local tok = self:cur(); self.pos = self.pos + 1; return tok
  end
  return nil
end

function Parser:expect(t)
  local tok = self:accept(t)
  if not tok then self:error("'" .. t .. "' expected") end
  return tok
end

function Parser:expectName()
  if not self:check("Name") then self:error("name expected") end
  local tok = self:cur(); self.pos = self.pos + 1; return tok.value
end

---------------------------------------------------------------------------
-- Type grammar (parsed then discarded).
---------------------------------------------------------------------------

function Parser:skipGenericParams()
  if not self:accept("<") then return end
  if self:check(">") then self:accept(">"); return end
  repeat
    self:expectName()
    self:accept("...")
    if self:accept("=") then self:parseType() end
  until not self:accept(",")
  self:expect(">")
end

function Parser:skipTypeArgs()
  -- assumes current token is '<'
  self:expect("<")
  if self:accept(">") then return end
  repeat
    self:parseType()
  until not self:accept(",")
  self:expect(">")
end

function Parser:parseTableType()
  self:expect("{")
  if self:accept("}") then return end
  repeat
    if self:accept("[") then
      self:parseType(); self:expect("]"); self:expect(":"); self:parseType()
    elseif self:check("Name") and self:la().type == ":" then
      self:expectName(); self:expect(":"); self:parseType()
    else
      self:parseType()
    end
  until not (self:accept(",") or self:accept(";"))
  self:expect("}")
end

-- Consume a parenthesised type list, possibly a function parameter list.
function Parser:parseParenType()
  self:expect("(")
  if not self:check(")") then
    repeat
      self:accept("...")
      -- named tuple entry `name: Type`
      if self:check("Name") and self:la().type == ":" then
        self:expectName(); self:expect(":")
      end
      self:parseType()
    until not self:accept(",")
  end
  self:expect(")")
end

function Parser:parseSimpleType()
  local t = self:cur()
  if t.type == "nil" or t.type == "true" or t.type == "false" then
    self.pos = self.pos + 1
  elseif t.type == "String" or t.type == "InterpString" then
    self.pos = self.pos + 1
  elseif t.type == "..." then
    self.pos = self.pos + 1; self:parseType()
  elseif t.type == "{" then
    self:parseTableType()
  elseif t.type == "(" then
    self:parseParenType()
    if self:accept("->") then self:parseReturnType() end
  elseif t.type == "Name" then
    if t.value == "typeof" and self:la().type == "(" then
      self.pos = self.pos + 1
      -- skip balanced parens
      self:expect("(")
      local depth = 1
      while depth > 0 do
        local c = self:cur().type
        if c == "eof" then self:error("unfinished typeof") end
        if c == "(" then depth = depth + 1 elseif c == ")" then depth = depth - 1 end
        self.pos = self.pos + 1
      end
    else
      self:expectName()
      while self:accept(".") do self:expectName() end
      if self:check("<") then self:skipTypeArgs() end
    end
  else
    self:error("type expected")
  end
end

function Parser:parseReturnType()
  if self:check("(") then
    self:parseParenType()
    if self:accept("->") then self:parseReturnType() end
  else
    self:parseType()
  end
end

function Parser:parseType()
  self:parseSimpleType()
  while self:accept("?") do end
  while self:check("|") or self:check("&") do
    self.pos = self.pos + 1
    self:parseSimpleType()
    while self:accept("?") do end
  end
  if self:accept("->") then self:parseReturnType() end
end

---------------------------------------------------------------------------
-- Statements.
---------------------------------------------------------------------------

-- Returns true if the given keyword token ends a block.
local BLOCK_END = {
  ["end"] = true, ["else"] = true, ["elseif"] = true,
  ["until"] = true, ["eof"] = true,
}

function Parser:parseBlock()
  local body = {}
  while not BLOCK_END[self:cur().type] do
    if self:check("return") then
      body[#body + 1] = self:parseReturn()
      break
    end
    local stat = self:parseStatement()
    if stat then body[#body + 1] = stat end
  end
  return { kind = "Block", body = body }
end

function Parser:parseStatement()
  local t = self:cur()
  local tt = t.type
  if tt == ";" then self.pos = self.pos + 1; return nil end
  if tt == "if" then return self:parseIf() end
  if tt == "while" then return self:parseWhile() end
  if tt == "do" then
    self.pos = self.pos + 1
    local body = self:parseBlock(); self:expect("end")
    return { kind = "Do", body = body }
  end
  if tt == "for" then return self:parseFor() end
  if tt == "repeat" then return self:parseRepeat() end
  if tt == "function" then return self:parseFunctionStat() end
  if tt == "local" then return self:parseLocal() end
  if tt == "break" then self.pos = self.pos + 1; return { kind = "Break" } end

  if tt == "Name" then
    -- contextual `continue`
    if t.value == "continue" and not EXPR_FOLLOW[self:la().type] then
      self.pos = self.pos + 1
      return { kind = "Continue" }
    end
    -- contextual `type Name =` / `type Name<`
    if t.value == "type" and self:la().type == "Name"
        and (self:la(2).type == "=" or self:la(2).type == "<") then
      return self:parseTypeAlias(false)
    end
    -- contextual `export type Name`
    if t.value == "export" and self:la().type == "Name" and self:la().value == "type" then
      self.pos = self.pos + 1
      return self:parseTypeAlias(true)
    end
  end

  return self:parseExprStatement()
end

function Parser:parseTypeAlias(exported)
  self.pos = self.pos + 1 -- 'type'
  self:expectName()
  self:skipGenericParams()
  self:expect("=")
  self:parseType()
  return { kind = "TypeAlias", exported = exported }
end

function Parser:parseReturn()
  self:expect("return")
  local exprs = {}
  if not BLOCK_END[self:cur().type] and not self:check(";") then
    exprs = self:parseExprList()
  end
  self:accept(";")
  return { kind = "Return", exprs = exprs }
end

function Parser:parseIf()
  self:expect("if")
  local clauses = {}
  local cond = self:parseExpr()
  self:expect("then")
  clauses[1] = { cond = cond, body = self:parseBlock() }
  while self:check("elseif") do
    self.pos = self.pos + 1
    local c = self:parseExpr()
    self:expect("then")
    clauses[#clauses + 1] = { cond = c, body = self:parseBlock() }
  end
  local elseBody = nil
  if self:accept("else") then elseBody = self:parseBlock() end
  self:expect("end")
  return { kind = "If", clauses = clauses, elseBody = elseBody }
end

function Parser:parseWhile()
  self:expect("while")
  local cond = self:parseExpr()
  self:expect("do")
  local body = self:parseBlock()
  self:expect("end")
  return { kind = "While", cond = cond, body = body }
end

function Parser:parseRepeat()
  self:expect("repeat")
  local body = self:parseBlock()
  self:expect("until")
  local cond = self:parseExpr()
  return { kind = "Repeat", body = body, cond = cond }
end

function Parser:parseFor()
  self:expect("for")
  local first = self:expectName()
  if self:check("=") then
    self.pos = self.pos + 1
    local startE = self:parseExpr()
    self:expect(",")
    local limitE = self:parseExpr()
    local stepE = nil
    if self:accept(",") then stepE = self:parseExpr() end
    self:expect("do")
    local body = self:parseBlock(); self:expect("end")
    return { kind = "NumericFor", var = first, start = startE,
      limit = limitE, step = stepE, body = body }
  end
  -- generic for: first already read; it may carry a type annotation
  if self:accept(":") then self:parseType() end
  local names = { first }
  while self:accept(",") do
    names[#names + 1] = self:expectName()
    if self:accept(":") then self:parseType() end
  end
  self:expect("in")
  local exprs = self:parseExprList()
  self:expect("do")
  local body = self:parseBlock(); self:expect("end")
  return { kind = "GenericFor", names = names, exprs = exprs, body = body }
end

-- `function a.b.c:d() ... end`
function Parser:parseFunctionStat()
  self:expect("function")
  local base = { kind = "Name", name = self:expectName() }
  local isMethod, methodName = false, nil
  while self:accept(".") do
    base = { kind = "Field", obj = base, name = self:expectName() }
  end
  if self:accept(":") then
    isMethod = true
    methodName = self:expectName()
  end
  local func = self:parseFuncBody(isMethod)
  return { kind = "FunctionDecl", target = base, isMethod = isMethod,
    methodName = methodName, func = func }
end

function Parser:parseLocal()
  self:expect("local")
  if self:accept("function") then
    local name = self:expectName()
    local func = self:parseFuncBody(false)
    return { kind = "LocalFunction", name = name, func = func }
  end
  local names = { self:expectName() }
  if self:accept(":") then self:parseType() end
  while self:accept(",") do
    names[#names + 1] = self:expectName()
    if self:accept(":") then self:parseType() end
  end
  local exprs = {}
  if self:accept("=") then exprs = self:parseExprList() end
  return { kind = "LocalAssign", names = names, exprs = exprs }
end

-- An expression statement is either a function call or an assignment
-- (plain, multi-target, or compound).
function Parser:parseExprStatement()
  local first = self:parseSuffixedExpr()
  local ct = self:cur().type
  if COMPOUND[ct] then
    self.pos = self.pos + 1
    local rhs = self:parseExpr()
    return { kind = "CompoundAssign", op = COMPOUND[ct], target = first, expr = rhs }
  end
  if ct == "=" or ct == "," then
    local targets = { first }
    while self:accept(",") do
      targets[#targets + 1] = self:parseSuffixedExpr()
    end
    self:expect("=")
    local exprs = self:parseExprList()
    return { kind = "Assign", targets = targets, exprs = exprs }
  end
  if first.kind ~= "Call" and first.kind ~= "MethodCall" then
    self:error("syntax error: unexpected expression statement")
  end
  return { kind = "CallStat", call = first }
end

---------------------------------------------------------------------------
-- Expressions.
---------------------------------------------------------------------------

function Parser:parseExprList()
  local list = { self:parseExpr() }
  while self:accept(",") do list[#list + 1] = self:parseExpr() end
  return list
end

function Parser:parseExpr(limit)
  limit = limit or 0
  local left
  local ut = self:cur().type
  if UNOPS[ut] then
    self.pos = self.pos + 1
    local operand = self:parseExpr(UNARY_PRI)
    left = { kind = "Unop", op = ut, operand = operand }
  else
    left = self:parseSimpleExpr()
  end
  while true do
    local op = self:cur().type
    local pri = BINPRI[op]
    if not pri or pri[1] <= limit then break end
    self.pos = self.pos + 1
    local right = self:parseExpr(pri[2])
    left = { kind = "Binop", op = op, lhs = left, rhs = right }
  end
  return left
end

-- simpleexp with optional trailing `:: Type` assertion (erased).
function Parser:parseSimpleExpr()
  local t = self:cur()
  local tt = t.type
  local node
  if tt == "Number" then
    self.pos = self.pos + 1
    node = { kind = "Number", value = t.value, raw = t.raw }
  elseif tt == "String" then
    self.pos = self.pos + 1
    node = { kind = "Str", value = t.value, quote = t.quote, long = t.long }
  elseif tt == "InterpString" then
    self.pos = self.pos + 1
    node = self:buildInterp(t.parts)
  elseif tt == "nil" then self.pos = self.pos + 1; node = { kind = "Nil" }
  elseif tt == "true" then self.pos = self.pos + 1; node = { kind = "True" }
  elseif tt == "false" then self.pos = self.pos + 1; node = { kind = "False" }
  elseif tt == "..." then self.pos = self.pos + 1; node = { kind = "Vararg" }
  elseif tt == "function" then
    self.pos = self.pos + 1
    node = self:parseFuncBody(false)
  elseif tt == "{" then
    node = self:parseTable()
  else
    node = self:parseSuffixedExpr()
  end
  while self:accept("::") do self:parseType() end
  return node
end

function Parser:parsePrimaryExpr()
  local t = self:cur()
  if t.type == "(" then
    self.pos = self.pos + 1
    local inner = self:parseExpr()
    self:expect(")")
    return { kind = "Paren", expr = inner }
  elseif t.type == "Name" then
    self.pos = self.pos + 1
    return { kind = "Name", name = t.value }
  end
  self:error("unexpected symbol")
end

function Parser:parseSuffixedExpr()
  local e = self:parsePrimaryExpr()
  while true do
    local t = self:cur()
    local tt = t.type
    if tt == "." then
      self.pos = self.pos + 1
      e = { kind = "Field", obj = e, name = self:expectName() }
    elseif tt == "[" then
      self.pos = self.pos + 1
      local idx = self:parseExpr()
      self:expect("]")
      e = { kind = "Index", obj = e, index = idx }
    elseif tt == ":" then
      self.pos = self.pos + 1
      local method = self:expectName()
      local args = self:parseCallArgs()
      e = { kind = "MethodCall", obj = e, method = method, args = args }
    elseif tt == "(" or tt == "{" or tt == "String" or tt == "InterpString" then
      local args = self:parseCallArgs()
      e = { kind = "Call", func = e, args = args }
    else
      break
    end
  end
  return e
end

function Parser:parseCallArgs()
  local t = self:cur()
  if t.type == "String" then
    self.pos = self.pos + 1
    return { { kind = "Str", value = t.value, quote = t.quote, long = t.long } }
  elseif t.type == "InterpString" then
    self.pos = self.pos + 1
    return { self:buildInterp(t.parts) }
  elseif t.type == "{" then
    return { self:parseTable() }
  elseif t.type == "(" then
    self.pos = self.pos + 1
    if self:accept(")") then return {} end
    local args = self:parseExprList()
    self:expect(")")
    return args
  end
  self:error("function arguments expected")
end

function Parser:parseTable()
  self:expect("{")
  local fields = {}
  while not self:check("}") do
    if self:check("[") then
      self.pos = self.pos + 1
      local key = self:parseExpr()
      self:expect("]"); self:expect("=")
      local val = self:parseExpr()
      fields[#fields + 1] = { type = "keyed", key = key, value = val }
    elseif self:check("Name") and self:la().type == "=" then
      local key = self:expectName()
      self:expect("=")
      local val = self:parseExpr()
      fields[#fields + 1] = { type = "named", key = key, value = val }
    else
      fields[#fields + 1] = { type = "item", value = self:parseExpr() }
    end
    if not (self:accept(",") or self:accept(";")) then break end
  end
  self:expect("}")
  return { kind = "Table", fields = fields }
end

function Parser:parseFuncBody(isMethod)
  self:skipGenericParams()
  self:expect("(")
  local params = {}
  local isVararg = false
  if not self:check(")") then
    repeat
      if self:accept("...") then
        isVararg = true
        if self:accept(":") then self:parseType() end
        break
      end
      params[#params + 1] = self:expectName()
      if self:accept(":") then self:parseType() end
    until not self:accept(",")
  end
  self:expect(")")
  if self:accept(":") then self:parseReturnType() end
  local body = self:parseBlock()
  self:expect("end")
  if isMethod then
    table.insert(params, 1, "self")
  end
  return { kind = "Function", params = params, isVararg = isVararg, body = body,
    implicitSelf = isMethod or false }
end

-- Lower an interpolated string to a node the emitter turns into
-- concatenation: `a{x}b` behaves as "a" .. tostring(x) .. "b".
function Parser:buildInterp(parts)
  local built = {}
  for _, p in ipairs(parts) do
    if p.kind == "str" then
      built[#built + 1] = { kind = "str", value = p.value }
    else
      local expr = Parser.parseExprString(p.source, self.chunkname)
      built[#built + 1] = { kind = "expr", expr = expr }
    end
  end
  return { kind = "InterpString", parts = built }
end

---------------------------------------------------------------------------
-- Entry points.
---------------------------------------------------------------------------

function Parser.parse(source, chunkname)
  local tokens = Lexer.new(source, chunkname):tokenize()
  local p = Parser.new(tokens, chunkname)
  local block = p:parseBlock()
  if not p:check("eof") then p:error("'<eof>' expected") end
  return { kind = "Chunk", body = block }
end

function Parser.parseExprString(source, chunkname)
  local tokens = Lexer.new(source, chunkname):tokenize()
  local p = Parser.new(tokens, chunkname)
  local e = p:parseExpr()
  if not p:check("eof") then p:error("malformed interpolation expression") end
  return e
end

return Parser
