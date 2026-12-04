-- Pass: VM-based virtualization tier.  [STAGE 2 - PLANNED]
--
-- Status: STUB. Verified no-op; enabling it does not change behavior yet.
--
-- Planned design (next stage) and its honest limits:
--   * Compile the body of an explicitly opted-in function to bytecode for a
--     small register VM, emitted alongside a Luau interpreter loop.
--   * Supported subset (planned): arithmetic/concat/compare/logical ops,
--     locals, upvalues (by reference), constants, if/while/numeric-for,
--     function calls, multiple returns, and varargs forwarding.
--   * NOT planned for the subset: metatable-sensitive hot paths are kept
--     correct but not accelerated; coroutine.yield across the VM boundary;
--     and any function using `continue` inside a virtualized loop until the
--     loop lowering lands.
--   * Costs (to be measured, budgeted by limits.maxRuntimeSlowdown):
--     virtualized functions run materially slower and the interpreter adds
--     fixed startup cost. Virtualization is therefore opt-in per function,
--     never whole-program.
--
-- This is the single most complex component; it ships only once its own
-- differential suite passes, so it is disabled and inert here.

local M = {}

function M.run(chunk, resolver, opts)
  if opts.functions and #opts.functions > 0 then
    io.stderr:write(
      "[virtualize] requested but not yet implemented (Stage 2); " ..
      "functions left un-virtualized.\n")
  end
  return { virtualized = 0, status = "stub" }
end

return M
