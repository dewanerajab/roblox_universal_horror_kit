--!strict
--[[
	Schema
	Declarative value validation. Used to validate the GameProfile before boot,
	and reusable for module settings and (from Phase 2) remote payloads.

	Usage:
		local schema = Schema.Record({
			Name = Schema.String({ MinLength = 1 }),
			MaxPlayers = Schema.Number({ Integer = true, Min = 1, Max = 100 }),
			Tags = Schema.Array(Schema.String(), { Optional = true }),
		})
		local ok, errors = Schema.Validate(schema, value)
		-- errors: { "MaxPlayers: expected number, got string", ... }
]]

export type Options = {
	Optional: boolean?,
	-- string
	MinLength: number?,
	MaxLength: number?,
	Pattern: string?,
	Enum: { any }?,
	-- number
	Min: number?,
	Max: number?,
	Integer: boolean?,
	-- number: allow math.huge / -math.huge (rejected by default)
	AllowInfinite: boolean?,
	-- instance: required class (checked with IsA)
	ClassName: string?,
	-- record
	AllowExtra: boolean?,
	-- custom check, returns an error message or nil
	Check: ((value: any) -> string?)?,
}

export type SchemaNode = {
	Kind: string,
	Options: Options,
	Fields: { [string]: SchemaNode }?,
	Item: SchemaNode?,
	Key: SchemaNode?,
	Value: SchemaNode?,
}

local Schema = {}

local function node(kind: string, options: Options?): SchemaNode
	return { Kind = kind, Options = options or {} }
end

function Schema.String(options: Options?): SchemaNode
	return node("string", options)
end

function Schema.Number(options: Options?): SchemaNode
	return node("number", options)
end

function Schema.Boolean(options: Options?): SchemaNode
	return node("boolean", options)
end

function Schema.Any(options: Options?): SchemaNode
	return node("any", options)
end

-- A Roblox Instance, optionally of a class (checked with IsA).
function Schema.Instance(options: Options?): SchemaNode
	return node("instance", options)
end

-- One of the listed literal values.
function Schema.Enum(values: { any }, options: Options?): SchemaNode
	local opts: Options = table.clone(options or {})
	opts.Enum = values
	return node("enum", opts)
end

-- A dictionary with known fields. Unknown fields are errors unless AllowExtra.
function Schema.Record(fields: { [string]: SchemaNode }, options: Options?): SchemaNode
	local result = node("record", options)
	result.Fields = fields
	return result
end

-- A dictionary whose keys and values follow one schema each.
function Schema.Map(key: SchemaNode, value: SchemaNode, options: Options?): SchemaNode
	local result = node("map", options)
	result.Key = key
	result.Value = value
	return result
end

-- A sequential array whose items follow one schema.
function Schema.Array(item: SchemaNode, options: Options?): SchemaNode
	local result = node("array", options)
	result.Item = item
	return result
end

local function join(path: string, key: any): string
	local segment = tostring(key)
	if path == "" then
		return segment
	end
	return path .. "." .. segment
end

local function label(path: string): string
	return if path == "" then "<root>" else path
end

local function validateNode(schema: SchemaNode, value: any, path: string, errors: { string })
	local options = schema.Options
	if value == nil then
		if not options.Optional then
			table.insert(errors, label(path) .. ": is required")
		end
		return
	end

	local kind = schema.Kind
	local actual = typeof(value)

	if kind == "enum" then
		local enumValues: { any } = options.Enum or {}
		if not table.find(enumValues, value) then
			local allowed = {}
			for _, item in enumValues do
				table.insert(allowed, tostring(item))
			end
			table.insert(
				errors,
				string.format(
					"%s: must be one of [%s], got %s",
					label(path),
					table.concat(allowed, ", "),
					tostring(value)
				)
			)
			return
		end
	elseif kind == "string" then
		if actual ~= "string" then
			table.insert(errors, string.format("%s: expected string, got %s", label(path), actual))
			return
		end
		if options.MinLength and #value < options.MinLength then
			table.insert(errors, string.format("%s: must be at least %d characters", label(path), options.MinLength))
		end
		if options.MaxLength and #value > options.MaxLength then
			table.insert(errors, string.format("%s: must be at most %d characters", label(path), options.MaxLength))
		end
		if options.Pattern and not string.match(value, options.Pattern) then
			table.insert(errors, string.format("%s: does not match pattern %s", label(path), options.Pattern))
		end
		if options.Enum and not table.find(options.Enum, value) then
			table.insert(errors, string.format("%s: '%s' is not an allowed value", label(path), value))
		end
	elseif kind == "number" then
		if actual ~= "number" or value ~= value then
			table.insert(errors, string.format("%s: expected number, got %s", label(path), actual))
			return
		end
		if not options.AllowInfinite and (value == math.huge or value == -math.huge) then
			table.insert(errors, string.format("%s: must be finite", label(path)))
			return
		end
		if options.Integer and math.floor(value) ~= value then
			table.insert(errors, string.format("%s: must be an integer", label(path)))
		end
		if options.Min and value < options.Min then
			table.insert(errors, string.format("%s: must be >= %s", label(path), tostring(options.Min)))
		end
		if options.Max and value > options.Max then
			table.insert(errors, string.format("%s: must be <= %s", label(path), tostring(options.Max)))
		end
	elseif kind == "instance" then
		if actual ~= "Instance" then
			table.insert(errors, string.format("%s: expected Instance, got %s", label(path), actual))
			return
		end
		if options.ClassName and not (value :: Instance):IsA(options.ClassName) then
			table.insert(errors, string.format("%s: expected a %s", label(path), options.ClassName))
		end
	elseif kind == "boolean" then
		if actual ~= "boolean" then
			table.insert(errors, string.format("%s: expected boolean, got %s", label(path), actual))
			return
		end
	elseif kind == "record" then
		if actual ~= "table" then
			table.insert(errors, string.format("%s: expected table, got %s", label(path), actual))
			return
		end
		local fields: { [string]: SchemaNode } = schema.Fields or {}
		for key, fieldSchema in fields do
			validateNode(fieldSchema, value[key], join(path, key), errors)
		end
		if not options.AllowExtra then
			for key in value do
				if type(key) ~= "string" or fields[key] == nil then
					table.insert(errors, string.format("%s: unknown field", join(path, key)))
				end
			end
		end
	elseif kind == "map" then
		if actual ~= "table" then
			table.insert(errors, string.format("%s: expected table, got %s", label(path), actual))
			return
		end
		for key, inner in value do
			local keyErrors = {}
			validateNode(schema.Key :: SchemaNode, key, "", keyErrors)
			if #keyErrors > 0 then
				table.insert(errors, string.format("%s: invalid key %s", label(path), tostring(key)))
			end
			validateNode(schema.Value :: SchemaNode, inner, join(path, key), errors)
		end
	elseif kind == "array" then
		if actual ~= "table" then
			table.insert(errors, string.format("%s: expected array, got %s", label(path), actual))
			return
		end
		local count = 0
		for _ in value do
			count += 1
		end
		if count ~= #value then
			table.insert(errors, string.format("%s: expected a sequential array", label(path)))
			return
		end
		if options.MaxLength and #value > options.MaxLength then
			table.insert(errors, string.format("%s: must have at most %d items", label(path), options.MaxLength))
		end
		for index, inner in value do
			validateNode(schema.Item :: SchemaNode, inner, join(path, index), errors)
		end
	elseif kind ~= "any" then -- "any" accepts every non-nil value
		table.insert(errors, string.format("%s: unknown schema kind %s", label(path), kind))
		return
	end

	if options.Check then
		local message = options.Check(value)
		if message then
			table.insert(errors, string.format("%s: %s", label(path), message))
		end
	end
end

--[[
	Validates `value` against `schema`.
	Returns (true, {}) when valid, or (false, errors) with one message per problem.
]]
function Schema.Validate(schema: SchemaNode, value: any, rootPath: string?): (boolean, { string })
	local errors = {}
	validateNode(schema, value, rootPath or "", errors)
	table.sort(errors)
	return #errors == 0, errors
end

return table.freeze(Schema)
