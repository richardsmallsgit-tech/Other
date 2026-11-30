--[[
	Context-table bootstrap pattern + minimal VM dispatch skeleton
	(standalone reference implementation)

	Instead of:   return (function(...) ... end)
	This returns a TABLE that:
	  - mixes array slots (helpers) with hash-keyed slots (named helpers)
	  - carries mutable state (a memo cache, a register file) as fields on itself
	  - has its real field names supplied at RUNTIME via a string list,
	    not hardcoded as identifiers anywhere in the source
	  - "boots" itself via a self-call (:m{...}) that performs the
	    name -> slot rewiring before handing back the real entry point
	  - the entry point is itself a `p`/instruction-pointer dispatch loop,
	    same shape as the sample's range-bisected `while true do if p... end end`

	Everything here is generic plumbing. Swap the `program` table and the
	handler bodies in `run` for your own instruction set.
]]

return ({
	-- [1] sandboxed env table (mirrors getfenv/_G pattern)
	setmetatable({}, { __index = getfenv and getfenv() or _G }),

	-- [2] a plain stdlib ref, used positionally like bit32.band was
	math.floor,

	-- named slot: a small helper built inline
	h = function(...)
		return { n = select("#", ...), ... }
	end,

	-- [3] array slot: state-prep closure (fills in self.F cache, registers, etc.)
	function(self)
		self.F = {}        -- memoization cache, built lazily
		self.consts = {}   -- place for decoded constants
		self.R = {}        -- "registers" the VM loop reads/writes
		return self
	end,

	-- [4] example "decode/resolve" method body -- cache-or-compute shape
	function(self, key, compute)
		local cached = self.F[key]
		if cached ~= nil then
			return cached
		end
		local v = compute()
		self.F[key] = v
		return v
	end,

	-- named slot: computed at construction time (IIFE), like `i=` above
	i = (function()
		local function pack_rest(t, i, n)
			if i > n then return end
			return t[i], pack_rest(t, i + 1, n)
		end
		return function(p)
			return pack_rest(p, 1, p.n)
		end
	end)(),

	{},  -- [5] empty array slot reserved for future state (e.g. a stack)

	--[[
		run: the real entry point. Shaped like the sample's dispatcher --
		an instruction pointer `p` driving a `while true do if p ... end end`
		tree instead of a flat opcode table. Each "opcode" below is just an
		index into `program`; the bisection on `p` picks which handler body
		runs, then `p` is reassigned to move to the next instruction (or a
		sentinel to fall out of the loop on return/halt).

		This is intentionally tiny (4 opcodes) so the shape is readable.
		Scale the bisection tree the same way the sample does: pick a
		midpoint opcode value, branch >/<=, recurse into each half.
	]]
	run = function(self, message)
		-- toy "program": a flat list of (op, operand) pairs
		-- op 1 = load constant into R[1]
		-- op 2 = print R[1]
		-- op 3 = append operand to R[1] (string concat)
		-- op 4 = halt, return R[1]
		local program = {
			{ op = 1, arg = message },
			{ op = 3, arg = " -- loaded" },
			{ op = 2 },
			{ op = 4 },
		}

		local R = self.R
		local p = 1          -- instruction pointer into `program`
		local op            -- current opcode, read each iteration

		while true do
			op = program[p] and program[p].op or -1

			-- range-bisected dispatch, same spirit as the sample:
			-- real pipelines would have many more opcodes and a deeper
			-- tree; with 4 ops a flat check reads clearer, but the shape
			-- below shows where you'd keep splitting on midpoints.
			if op <= 2 then
				if op == 1 then
					R[1] = program[p].arg
					p = p + 1
				elseif op == 2 then
					print(R[1])
					p = p + 1
				else
					-- op < 1 or missing instruction: treat as halt
					return R[1]
				end
			else
				if op == 3 then
					R[1] = tostring(R[1]) .. program[p].arg
					p = p + 1
				elseif op == 4 then
					return R[1]
				else
					error(("run: unknown opcode %s"):format(tostring(op)))
				end
			end
		end
	end,

	--[[
		`m` is the bootstrap/loader method. It is called as self:m(names, entry, ...)
		right after the table literal closes. Its job:

		  1. Walk `names`, and for each slot i, alias self.realname = self at i
		     so the "real" method/field names only exist as data
		     (the string list) rather than as identifiers in the code.
		  2. Locate the designated entry-point field (by its real name)
		     and tail-call into it with the original varargs.

		Anything inspecting the source for calls like self:resolve(...)
		finds nothing -- those names don't appear until this runs.
	]]
	m = function(self, names, entry_name, ...)
		for i = 1, #names do
			local realname = names[i]
			if self[realname] == nil then
				self[realname] = self[i]
			end
		end

		-- run any one-time state-prep step first (the slot aliased to
		-- "prep" above) -- mirrors the sample's repeat-loops that build
		-- up self._ / self.F before the real dispatcher ever runs
		if type(self.prep) == "function" then
			self:prep()
		end

		local entry = self[entry_name]
		if type(entry) ~= "function" then
			error("context bootstrap: entry point not found")
		end

		return entry(self, ...)
	end,

}):m(
	-- runtime key list: position i -> real field name for array slot i
	{ "sandbox", "num", "prep", "resolve", [6] = "stack" },
	-- entry point field name -- assigned above by hash key ("run")
	"run",

	-- example payload args forwarded to entry point
	"hello from the bootstrapped context"
)
