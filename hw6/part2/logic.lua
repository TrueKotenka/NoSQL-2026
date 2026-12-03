local fiber = require('fiber')

local M = {}
local array_mt = {__serialize = 'seq'}
local max_id = 9007199254740991

-- Vinyl reads may yield. Serialize writes that check references across engines.
local lock = fiber.channel(1)
lock:put(true)

local function serialized(operation, ...)
    lock:get()
    local ok, result, status, message = pcall(operation, ...)
    lock:put(true)
    if not ok then
        error(result, 0)
    end
    return result, status, message
end

local function integer_in_range(value, min, max)
    if type(value) == 'cdata' then
        value = tonumber(value)
    end
    return type(value) == 'number' and value >= min and value <= max and value % 1 == 0
end

local function parse_integer(value, min, max)
    if type(value) == 'string' and value:match('^%d+$') then
        local number = tonumber(value)
        if integer_in_range(number, min, max) then
            return number
        end
    end
end

function M.parse_id(value)
    return parse_integer(value, 1, max_id)
end

local function parse_limit(value)
    if value == nil then
        return 20
    end
    return parse_integer(value, 1, 100)
end

local function valid_name(value)
    return type(value) == 'string' and #value <= 100 and value:find('%S') ~= nil
end

local function valid_category(value)
    return type(value) == 'string' and #value <= 32 and value:match('^[a-z][a-z0-9_-]*$') ~= nil
end

local function member_tuple(id, data)
    if not valid_name(data.name) then
        return nil, 400, 'name is required and must fit in 100 bytes'
    end
    return {id, data.name}
end

local function tool_tuple(id, data)
    if not valid_name(data.name) then
        return nil, 400, 'name is required and must fit in 100 bytes'
    end
    if not valid_category(data.category) then
        return nil, 400, 'category must be a lowercase slug of 1 to 32 characters'
    end
    if not integer_in_range(data.loan_days, 1, 14) then
        return nil, 400, 'loan_days must be an integer between 1 and 14'
    end
    return {id, data.name, data.category, data.loan_days}
end

local function loan_tuple(id, data)
    if not integer_in_range(data.member_id, 1, max_id) then
        return nil, 400, 'member_id must be a positive integer'
    end
    if not integer_in_range(data.tool_id, 1, max_id) then
        return nil, 400, 'tool_id must be a positive integer'
    end
    if not integer_in_range(data.days, 1, 14) then
        return nil, 400, 'days must be an integer between 1 and 14'
    end
    if box.space.members:get(data.member_id) == nil then
        return nil, 404, 'member not found'
    end
    local tool = box.space.tools:get(data.tool_id)
    if tool == nil then
        return nil, 404, 'tool not found'
    end
    if data.days > tool.loan_days then
        return nil, 400, 'days exceeds tool loan_days'
    end
    return {id, data.member_id, data.tool_id, data.days}
end

local tuple_for = {members = member_tuple, tools = tool_tuple, loans = loan_tuple}
local missing_message = {members = 'member not found', tools = 'tool not found', loans = 'loan not found'}
local loan_index = {members = 'by_member', tools = 'by_tool'}

function M.get(resource, id)
    local tuple = box.space[resource]:get(id)
    if tuple == nil then
        return nil, 404, missing_message[resource]
    end
    return tuple:tomap({names_only = true})
end

function M.list(resource, raw_limit, category)
    local limit = parse_limit(raw_limit)
    if not limit then
        return nil, 400, 'limit must be an integer between 1 and 100'
    end

    local space = box.space[resource]
    local tuples
    if category == nil then
        tuples = space:select({}, {limit = limit})
    else
        if not valid_category(category) then
            return nil, 400, 'category must be a lowercase slug of 1 to 32 characters'
        end
        tuples = space.index.by_category:select({category}, {iterator = 'EQ', limit = limit})
    end

    local items = setmetatable({}, array_mt)
    for _, tuple in ipairs(tuples) do
        items[#items + 1] = tuple:tomap({names_only = true})
    end
    return {items = items}
end

local function create(resource, data)
    local id = data.id
    if not integer_in_range(id, 1, max_id) then
        return nil, 400, 'id must be a positive integer'
    end
    local space = box.space[resource]
    if space:get(id) ~= nil then
        return nil, 409, 'id already exists'
    end
    local tuple, status, message = tuple_for[resource](id, data)
    if not tuple then
        return nil, status, message
    end
    return space:insert(tuple):tomap({names_only = true})
end

function M.create(resource, data)
    return serialized(create, resource, data)
end

local function update(resource, id, data)
    local space = box.space[resource]
    local current = space:get(id)
    if current == nil then
        return nil, 404, missing_message[resource]
    end
    local tuple, status, message = tuple_for[resource](id, data)
    if not tuple then
        return nil, status, message
    end

    if resource == 'tools' and data.loan_days < current.loan_days then
        for _, loan in box.space.loans.index.by_tool:pairs({id}, {iterator = 'EQ'}) do
            if loan.days > data.loan_days then
                return nil, 409, 'loan_days cannot be shorter than an existing loan'
            end
        end
    end
    return space:replace(tuple):tomap({names_only = true})
end

function M.update(resource, id, data)
    return serialized(update, resource, id, data)
end

local function delete(resource, id)
    local space = box.space[resource]
    -- Vinyl returns nil from delete even when the tuple existed.
    if space:get(id) == nil then
        return nil, 404, missing_message[resource]
    end
    local index_name = loan_index[resource]
    if index_name and #box.space.loans.index[index_name]:select({id}, {iterator = 'EQ', limit = 1}) > 0 then
        return nil, 409, 'record has linked loans'
    end
    space:delete(id)
    return true
end

function M.delete(resource, id)
    return serialized(delete, resource, id)
end

local function member_loans(id, raw_limit)
    local limit = parse_limit(raw_limit)
    if not limit then
        return nil, 400, 'limit must be an integer between 1 and 100'
    end
    if box.space.members:get(id) == nil then
        return nil, 404, 'member not found'
    end

    local tuples = box.space.loans.index.by_member:select({id}, {iterator = 'EQ', limit = limit})
    local items = setmetatable({}, array_mt)
    for _, tuple in ipairs(tuples) do
        local loan = tuple:tomap({names_only = true})
        loan.tool = box.space.tools:get(tuple.tool_id):tomap({names_only = true})
        items[#items + 1] = loan
    end
    return {items = items}
end

function M.member_loans(id, limit)
    return serialized(member_loans, id, limit)
end

return M
