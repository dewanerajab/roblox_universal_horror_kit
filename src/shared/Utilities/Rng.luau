--!strict
--[[
	Rng
	Small deterministic random number generator (xorshift32). The same seed
	gives the same sequence on the server, the client and in tests, which
	Roblox's Random does not promise across engine versions. Used for
	procedural generation and anything that must be reproducible from a seed.

		local rng = Rng.new(12345)
		rng:NextNumber()            --> [0, 1)
		rng:NextInteger(1, 6)       --> 1..6
		rng:Pick({ "a", "b" })      --> one element
		rng:Weighted({ a = 3, b = 1 }) --> "a" three times as often (keys sorted first)
		rng:Shuffle(list)           --> shuffles in place, returns list
]]

local Rng = {}
Rng.__index = Rng

export type Rng = typeof(setmetatable({} :: { _state: number }, Rng))

function Rng.new(seed: number?): Rng
	local state = math.floor(math.abs(seed or os.time())) % 4294967296
	if state == 0 then
		state = 2463534242
	end
	return setmetatable({ _state = state }, Rng)
end

function Rng.NextUInt(self: Rng): number
	local x = self._state
	x = bit32.bxor(x, bit32.lshift(x, 13))
	x = bit32.bxor(x, bit32.rshift(x, 17))
	x = bit32.bxor(x, bit32.lshift(x, 5))
	self._state = x
	return x
end

function Rng.NextNumber(self: Rng): number
	return Rng.NextUInt(self) / 4294967296
end

function Rng.NextInteger(self: Rng, min: number, max: number): number
	assert(max >= min, "NextInteger: max must be >= min")
	return min + math.floor(Rng.NextNumber(self) * (max - min + 1))
end

function Rng.Pick<T>(self: Rng, list: { T }): T?
	if #list == 0 then
		return nil
	end
	return list[Rng.NextInteger(self, 1, #list)]
end

function Rng.Shuffle<T>(self: Rng, list: { T }): { T }
	for i = #list, 2, -1 do
		local j = Rng.NextInteger(self, 1, i)
		list[i], list[j] = list[j], list[i]
	end
	return list
end

function Rng.Weighted(self: Rng, weights: { [string]: number }): string?
	local keys = {}
	local total = 0
	for key, weight in weights do
		if weight > 0 then
			table.insert(keys, key)
			total += weight
		end
	end
	if total <= 0 then
		return nil
	end
	table.sort(keys)
	local roll = Rng.NextNumber(self) * total
	for _, key in keys do
		roll -= weights[key]
		if roll < 0 then
			return key
		end
	end
	return keys[#keys]
end

return table.freeze(Rng)
