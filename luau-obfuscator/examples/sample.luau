--!strict
-- A small Luau module exercising types, methods, varargs, and continue.
local Queue = {}
Queue.__index = Queue

export type Queue<T> = { _items: { T }, push: (self: Queue<T>, T) -> () }

function Queue.new<T>(): Queue<T>
	return setmetatable({ _items = {} }, Queue) :: any
end

function Queue:push(v)
	self._items[#self._items + 1] = v
end

function Queue:drain(): number
	local total = 0
	for _, v in ipairs(self._items) do
		if type(v) ~= "number" then
			continue
		end
		total += v
	end
	return total
end

local q = Queue.new()
q:push(10); q:push("skip"); q:push(32)
local msg = `drained {q:drain()} from {#q._items} items`
print(msg)
return q:drain()
