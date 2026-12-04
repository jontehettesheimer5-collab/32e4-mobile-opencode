-- AST helpers: binding symbols and a generic structural walker.
--
-- Nodes are plain tables tagged with a `kind` field (created in parser.lua).
-- A Symbol is the identity of one binding (a local, parameter, loop
-- variable, or local function). Declarations and the Name references that
-- resolve to them share the same Symbol object, so renaming is a single
-- mutation of `symbol.name` that the emitter reads back everywhere.

local ast = {}

local Symbol = {}
Symbol.__index = Symbol

function ast.newSymbol(original, kind)
  return setmetatable({
    original = original, -- source name, never mutated
    name = original,     -- effective name the emitter prints (mutable)
    kind = kind or "local",
    renamed = false,
  }, Symbol)
end

-- Effective printed name for a binding slot: the symbol's current name,
-- or the literal fallback when unresolved (e.g. a global).
function ast.nameOf(symbol, fallback)
  if symbol then return symbol.name end
  return fallback
end

-- Children schema: for each kind, the ordered list of fields that hold a
-- child node or a list of child nodes. Keeps the walker and any
-- traversal-based pass from hard-coding node internals in many places.
-- Fields holding plain data (strings, symbols) are intentionally omitted.
local CHILD_NODES = {
  Block      = { list = { "body" } },
  LocalAssign= { list = { "exprs" } },
  LocalFunction = { node = { "func" } },
  FunctionDecl  = { node = { "target", "func" } },
  Assign     = { list = { "targets", "exprs" } },
  CompoundAssign = { node = { "target", "expr" } },
  CallStat   = { node = { "call" } },
  Do         = { node = { "body" } },
  While      = { node = { "cond", "body" } },
  Repeat     = { node = { "body", "cond" } },
  NumericFor = { node = { "start", "limit", "step", "body" } },
  GenericFor = { list = { "exprs" }, node = { "body" } },
  Return     = { list = { "exprs" } },
  Break      = {},
  Continue   = {},
  TypeAlias  = {},
  Raw        = {},
  -- expressions
  Nil = {}, True = {}, False = {}, Vararg = {}, Number = {}, Str = {},
  Name = {},
  Index = { node = { "obj", "index" } },
  Field = { node = { "obj" } },
  Call  = { node = { "func" }, list = { "args" } },
  MethodCall = { node = { "obj" }, list = { "args" } },
  Function = { node = { "body" } },
  Binop = { node = { "lhs", "rhs" } },
  Unop  = { node = { "operand" } },
  Paren = { node = { "expr" } },
  -- If and Table and InterpString have bespoke shapes handled below.
  If = {},
  Table = {},
  InterpString = {},
}

-- Visit every direct child node of `node`, calling fn(child, replaceFn).
-- Used by passes that rewrite expressions. `replaceFn(newNode)` swaps the
-- child in place.
function ast.eachChild(node, fn)
  local schema = CHILD_NODES[node.kind]
  if schema then
    if schema.node then
      for _, field in ipairs(schema.node) do
        local c = node[field]
        if c then fn(c, function(n) node[field] = n end) end
      end
    end
    if schema.list then
      for _, field in ipairs(schema.list) do
        local arr = node[field]
        if arr then
          for i = 1, #arr do
            local c = arr[i]
            fn(c, function(n) arr[i] = n end)
          end
        end
      end
    end
  end
  if node.kind == "If" then
    for _, clause in ipairs(node.clauses) do
      fn(clause.cond, function(n) clause.cond = n end)
      fn(clause.body, function(n) clause.body = n end)
    end
    if node.elseBody then
      fn(node.elseBody, function(n) node.elseBody = n end)
    end
  elseif node.kind == "Table" then
    for _, f in ipairs(node.fields) do
      if f.type == "keyed" then fn(f.key, function(n) f.key = n end) end
      fn(f.value, function(n) f.value = n end)
    end
  elseif node.kind == "InterpString" then
    for _, p in ipairs(node.parts) do
      if p.kind == "expr" then fn(p.expr, function(n) p.expr = n end) end
    end
  end
end

-- Depth-first walk invoking enter(node) before descending.
function ast.walk(node, enter)
  if not node or type(node) ~= "table" or not node.kind then return end
  enter(node)
  ast.eachChild(node, function(child) ast.walk(child, enter) end)
end

return ast
