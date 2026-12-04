-- Scope-aware name resolution.
--
-- Walks the AST building nested lexical scopes and attaches a shared
-- Symbol to every binding and to every Name that resolves to it. Globals
-- are left unresolved (symbol == nil) and their names collected so the
-- renamer can avoid colliding with them.
--
-- Lua scoping subtleties handled explicitly:
--   * `local x = EXPR` : EXPR is resolved BEFORE x is declared.
--   * `local function f`: f is declared BEFORE its body (recursion).
--   * `repeat BODY until COND`: COND resolves in BODY's scope.
--   * numeric/generic for variables and parameters are block-scoped.
--   * a method's implicit `self` is pinned (never renamed) so `:` syntax
--     stays valid.

local ast = require("ast")

local Resolver = {}
Resolver.__index = Resolver

function Resolver.new()
  return setmetatable({
    scope = nil,
    funcDepth = 0,
    symbols = {},      -- all binding Symbols, in declaration order
    globals = {},      -- set: global name -> true
    globalList = {},   -- global names in first-seen order
  }, Resolver)
end

function Resolver:push(isFunction)
  if isFunction then self.funcDepth = self.funcDepth + 1 end
  self.scope = { vars = {}, parent = self.scope, isFunction = isFunction,
    funcDepth = self.funcDepth }
end

function Resolver:pop()
  if self.scope.isFunction then self.funcDepth = self.funcDepth - 1 end
  self.scope = self.scope.parent
end

function Resolver:declare(name, kind)
  local sym = ast.newSymbol(name, kind)
  sym.funcDepth = self.funcDepth
  self.scope.vars[name] = sym
  self.symbols[#self.symbols + 1] = sym
  return sym
end

function Resolver:resolve(name)
  local s = self.scope
  while s do
    local sym = s.vars[name]
    if sym then
      if s.funcDepth < self.funcDepth then sym.captured = true end
      return sym
    end
    s = s.parent
  end
  if not self.globals[name] then
    self.globals[name] = true
    self.globalList[#self.globalList + 1] = name
  end
  return nil
end

---------------------------------------------------------------------------

function Resolver:block(block)
  for _, stat in ipairs(block.body) do self:stat(stat) end
end

function Resolver:stat(node)
  local k = node.kind
  if k == "LocalAssign" then
    for _, e in ipairs(node.exprs) do self:expr(e) end
    node.symbols = {}
    for i, name in ipairs(node.names) do
      node.symbols[i] = self:declare(name, "local")
    end
  elseif k == "LocalFunction" then
    node.symbol = self:declare(node.name, "localfunc")
    self:expr(node.func)
  elseif k == "FunctionDecl" then
    self:expr(node.target)
    self:expr(node.func)
  elseif k == "Assign" then
    for _, t in ipairs(node.targets) do self:expr(t) end
    for _, e in ipairs(node.exprs) do self:expr(e) end
  elseif k == "CompoundAssign" then
    self:expr(node.target); self:expr(node.expr)
  elseif k == "CallStat" then
    self:expr(node.call)
  elseif k == "Do" then
    self:push(false); self:block(node.body); self:pop()
  elseif k == "While" then
    self:expr(node.cond)
    self:push(false); self:block(node.body); self:pop()
  elseif k == "Repeat" then
    self:push(false)
    self:block(node.body)
    self:expr(node.cond) -- condition sees body locals
    self:pop()
  elseif k == "If" then
    for _, c in ipairs(node.clauses) do
      self:expr(c.cond)
      self:push(false); self:block(c.body); self:pop()
    end
    if node.elseBody then
      self:push(false); self:block(node.elseBody); self:pop()
    end
  elseif k == "NumericFor" then
    self:expr(node.start); self:expr(node.limit)
    if node.step then self:expr(node.step) end
    self:push(false)
    node.varSymbol = self:declare(node.var, "loop")
    self:block(node.body)
    self:pop()
  elseif k == "GenericFor" then
    for _, e in ipairs(node.exprs) do self:expr(e) end
    self:push(false)
    node.symbols = {}
    for i, name in ipairs(node.names) do
      node.symbols[i] = self:declare(name, "loop")
    end
    self:block(node.body)
    self:pop()
  elseif k == "Return" then
    for _, e in ipairs(node.exprs) do self:expr(e) end
  elseif k == "Break" or k == "Continue" or k == "TypeAlias" then
    -- no bindings or references
  else
    error("resolve: unknown stat kind " .. tostring(k))
  end
end

function Resolver:expr(node)
  local k = node.kind
  if k == "Name" then
    node.symbol = self:resolve(node.name)
  elseif k == "Field" then
    self:expr(node.obj)
  elseif k == "Index" then
    self:expr(node.obj); self:expr(node.index)
  elseif k == "Call" then
    self:expr(node.func)
    for _, a in ipairs(node.args) do self:expr(a) end
  elseif k == "MethodCall" then
    self:expr(node.obj)
    for _, a in ipairs(node.args) do self:expr(a) end
  elseif k == "Function" then
    self:push(true)
    node.paramSymbols = {}
    for i, p in ipairs(node.params) do
      local sym = self:declare(p, "param")
      if node.implicitSelf and i == 1 then sym.pinned = true; sym.kind = "self" end
      node.paramSymbols[i] = sym
    end
    self:block(node.body)
    self:pop()
  elseif k == "Table" then
    for _, f in ipairs(node.fields) do
      if f.type == "keyed" then self:expr(f.key) end
      self:expr(f.value)
    end
  elseif k == "Binop" then
    self:expr(node.lhs); self:expr(node.rhs)
  elseif k == "Unop" then
    self:expr(node.operand)
  elseif k == "Paren" then
    self:expr(node.expr)
  elseif k == "InterpString" then
    for _, p in ipairs(node.parts) do
      if p.kind == "expr" then self:expr(p.expr) end
    end
  elseif k == "Number" or k == "Str" or k == "Nil" or k == "True"
      or k == "False" or k == "Vararg" then
    -- literals: nothing to resolve
  else
    error("resolve: unknown expr kind " .. tostring(k))
  end
end

-- Resolve a whole chunk. Returns the resolver (symbols, globals available).
function Resolver.run(chunk)
  local r = Resolver.new()
  r:push(true) -- main chunk is a function boundary (has its own ...)
  r:block(chunk.body)
  r:pop()
  return r
end

return Resolver
