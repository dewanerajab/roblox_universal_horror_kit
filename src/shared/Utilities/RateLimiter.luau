--!strict
--[[
	RateLimiter
	Token-bucket limiter keyed by any value (usually a Player). Each key may
	burst up to `Burst` requests, refilled at `Rate` tokens per second.
	RemoteManager uses one limiter per remote.

	Usage:
		local limiter = RateLimiter.new({ Rate = 5, Burst = 10 })
		if not limiter:Check(player) then return end -- drop the request
		limiter:Forget(player)                         -- on PlayerRemoving
]]

export type Options = {
	Rate: number,
	Burst: number?,
	Clock: (() -> number)?,
}

type Bucket = { tokens: number, updated: number }

local RateLimiter = {}
RateLimiter.__index = RateLimiter

type RateLimiterData = {
	_rate: number,
	_burst: number,
	_clock: () -> number,
	_buckets: { [any]: Bucket },
}

export type RateLimiter = typeof(setmetatable({} :: RateLimiterData, RateLimiter))

function RateLimiter.new(options: Options): RateLimiter
	assert(type(options.Rate) == "number" and options.Rate > 0, "RateLimiter Rate must be a positive number")
	local burst = options.Burst or options.Rate
	assert(burst >= 1, "RateLimiter Burst must be at least 1")
	return setmetatable(
		{
			_rate = options.Rate,
			_burst = burst,
			_clock = options.Clock or os.clock,
			_buckets = {},
		} :: RateLimiterData,
		RateLimiter
	)
end

-- Consumes one token for `key`. Returns false when the key is over its limit.
function RateLimiter.Check(self: RateLimiter, key: any): boolean
	local now = self._clock()
	local bucket = self._buckets[key]
	if not bucket then
		bucket = { tokens = self._burst, updated = now }
		self._buckets[key] = bucket
	else
		local refill = (now - bucket.updated) * self._rate
		bucket.tokens = math.min(self._burst, bucket.tokens + refill)
		bucket.updated = now
	end
	if bucket.tokens < 1 then
		return false
	end
	bucket.tokens -= 1
	return true
end

-- Drops stored state for a key (call when a player leaves).
function RateLimiter.Forget(self: RateLimiter, key: any)
	self._buckets[key] = nil
end

return RateLimiter
