local username = os.getenv('TARANTOOL_USER') or 'workshop_client'
local password = os.getenv('TARANTOOL_PASSWORD') or 'workshop_demo'
local port = os.getenv('TARANTOOL_PORT') or '3301'

box.cfg({})

local members = box.schema.space.create('members', {
    engine = 'memtx',
    if_not_exists = true,
    format = {
        { name = 'id', type = 'unsigned' },
        { name = 'name', type = 'string' },
    },
})
members:create_index('primary', { parts = { 'id' }, if_not_exists = true })

local tools = box.schema.space.create('tools', {
    engine = 'memtx',
    if_not_exists = true,
    format = {
        { name = 'id', type = 'unsigned' },
        { name = 'name', type = 'string' },
        { name = 'category', type = 'string' },
        { name = 'loan_days', type = 'unsigned' },
    },
})
tools:create_index('primary', { parts = { 'id' }, if_not_exists = true })

function _G.create_tool_checked(tool)
    if type(tool) ~= 'table' then
        box.error(box.error.ILLEGAL_PARAMS, 'tool must be an object')
    end
    if type(tool.name) ~= 'string' or not tool.name:find('%S') then
        box.error(box.error.ILLEGAL_PARAMS, 'name is required')
    end
    if type(tool.category) ~= 'string' or not tool.category:find('%S') then
        box.error(box.error.ILLEGAL_PARAMS, 'category is required')
    end
    if tool.id == nil then
        box.error(box.error.ILLEGAL_PARAMS, 'id is required')
    end
    local days = tool.loan_days
    if type(days) ~= 'number' or days < 1 or days > 14 or days % 1 ~= 0 then
        box.error(box.error.ILLEGAL_PARAMS, 'loan_days must be an integer from 1 to 14')
    end
    return tools:insert({ tool.id, tool.name, tool.category, days })
end

box.schema.func.create('create_tool_checked', { if_not_exists = true })
box.schema.user.create(username, { password = password, if_not_exists = true })
box.schema.user.grant(username, 'read,write', 'space', 'members', { if_not_exists = true })
box.schema.user.grant(username, 'read,write', 'space', 'tools', { if_not_exists = true })
box.schema.user.grant(username, 'execute', 'function', 'create_tool_checked', { if_not_exists = true })

box.cfg({ listen = '0.0.0.0:' .. port })
