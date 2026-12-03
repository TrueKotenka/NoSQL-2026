local M = {}

local function create_space(name, engine, format)
    local space = box.schema.space.create(name, {
        engine = engine,
        format = format,
        if_not_exists = true,
    })
    space:create_index('primary', {parts = {format[1].name}, if_not_exists = true})
    return space
end

function M.init()
    create_space('members', 'memtx', {
        {name = 'id', type = 'unsigned'},
        {name = 'name', type = 'string'},
    })

    local tools = create_space('tools', 'memtx', {
        {name = 'id', type = 'unsigned'},
        {name = 'name', type = 'string'},
        {name = 'category', type = 'string'},
        {name = 'loan_days', type = 'unsigned'},
    })
    tools:create_index('by_category', {
        parts = {'category', 'id'},
        if_not_exists = true,
    })

    local loans = create_space('loans', 'vinyl', {
        {name = 'id', type = 'unsigned'},
        {name = 'member_id', type = 'unsigned'},
        {name = 'tool_id', type = 'unsigned'},
        {name = 'days', type = 'unsigned'},
    })
    loans:create_index('by_member', {
        parts = {'member_id', 'id'},
        if_not_exists = true,
    })
    loans:create_index('by_tool', {
        parts = {'tool_id', 'id'},
        if_not_exists = true,
    })

    create_space('workshop_meta', 'memtx', {
        {name = 'key', type = 'string'},
    })
end

function M.describe()
    local spaces = {}
    for _, name in ipairs({'members', 'tools', 'loans'}) do
        local space = box.space[name]
        local format = space:format()
        local indexes = {}
        for id = 0, #space.index do
            local index = space.index[id]
            local parts = {}
            for _, part in ipairs(index.parts) do
                parts[#parts + 1] = {field = format[part.fieldno].name, type = part.type}
            end
            indexes[#indexes + 1] = {name = index.name, unique = index.unique, parts = parts}
        end
        spaces[#spaces + 1] = {
            name = name,
            engine = space.engine,
            count = space:count(),
            format = format,
            indexes = indexes,
        }
    end
    return {spaces = spaces}
end

return M
