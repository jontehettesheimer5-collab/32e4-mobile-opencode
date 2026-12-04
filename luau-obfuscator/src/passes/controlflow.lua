-- Pass: selective control-flow transformation.  [STAGE 2 - PLANNED]
--
-- Status: STUB. This is intentionally a verified no-op so that enabling it
-- can never change program behavior while the real implementation is under
-- development. It returns the AST untouched.
--
-- Planned design (next stage):
--   * Opaque predicates built from already-proven-constant subexpressions
--     (never from runtime values whose evaluation could have side effects).
--   * Basic-block dispatch (a `while`/numeric state machine) applied ONLY
--     to functions with no `goto`-like cross-block jumps and no bare
--     `break`/`continue` that would need relabelling, selected per the
--     scope facts already computed.
--   * Every transform is required to pass the differential test corpus
--     before it is enabled in any preset.

local M = {}

function M.run(chunk, opts)
  -- Deliberately do nothing. See module header.
  return { transformed = 0, status = "stub" }
end

return M
