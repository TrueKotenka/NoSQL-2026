local clock = require('clock')
local json = require('json')
local net_box = require('net.box')

local host = os.getenv('TARANTOOL_HOST') or '127.0.0.1'
local port = os.getenv('TARANTOOL_PORT') or '3301'
local username = os.getenv('TARANTOOL_USER') or 'workshop_client'
local password = os.getenv('TARANTOOL_PASSWORD') or 'workshop_demo'
local request = { timeout = 5 }

local seed = {
    { space = 'members', tuples = {
        { 1, 'Ava Brooks' },
        { 2, 'Ben Ortiz' },
        { 3, 'Chloe Park' },
        { 4, 'Dan Silva' },
        { 5, 'Emma Reed' },
    } },
    { space = 'tools', tuples = {
        { 101, 'Cordless Drill', 'woodworking', 7 },
        { 102, 'Jigsaw', 'woodworking', 7 },
        { 103, 'Digital Multimeter', 'electronics', 5 },
        { 104, 'Hex Key Set', 'hand-tools', 14 },
        { 105, 'Orbital Sander', 'woodworking', 5 },
    } },
}

local function show_schema(conn)
    for _, group in ipairs(seed) do
        local space = assert(conn.space[group.space], 'missing space ' .. group.space)
        local index = assert(space.index.primary, 'missing primary index for ' .. group.space)
        local format = space:format()
        local fields = {}
        for _, field in ipairs(format) do
            table.insert(fields, string.format('%s %s', field.name, field.type))
        end
        local part = index.parts[1]
        assert(space.engine == 'memtx' and index.unique and #index.parts == 1
            and part.type == 'unsigned' and format[part.fieldno].name == 'id')
        print(string.format('SCHEMA %s engine=%s format=[%s]', space.name, space.engine, table.concat(fields, ', ')))
        print(string.format('SCHEMA %s.%s %s unique (id unsigned)', space.name, index.name, index.type))
    end
end

local function seed_data(conn)
    for _, group in ipairs(seed) do
        local space = conn.space[group.space]
        local inserted = 0
        for _, tuple in ipairs(group.tuples) do
            local ok, result = pcall(space.insert, space, tuple, request)
            if ok then
                inserted = inserted + 1
            elseif result.code ~= box.error.TUPLE_FOUND then
                error(result, 0)
            end
        end
        print(string.format('SEED %s inserted=%d existing=%d', space.name, inserted, #group.tuples - inserted))
    end
end

local function demo_crud(space, key)
    local inserted = space:insert({ key[1], 'Demo member' }, request)
    print('CRUD members:insert => ' .. json.encode(inserted))
    local found = space.index.primary:get(key, request)
    assert(json.encode(found) == json.encode(inserted), 'primary lookup differs from insert')
    print('CRUD members.index.primary:get => ' .. json.encode(found))
    local updated = space:update(key, { { '=', 2, 'Updated demo member' } }, request)
    assert(updated[2] == 'Updated demo member', 'update did not change the name')
    print('CRUD members:update => ' .. json.encode(updated))
    local deleted = space:delete(key, request)
    assert(json.encode(deleted) == json.encode(updated), 'delete did not return the updated tuple')
    print('CRUD members:delete => ' .. json.encode(deleted))
    found = space.index.primary:get(key, request)
    assert(found == nil, 'tuple still exists after delete')
    print('CRUD members.index.primary:get after delete => null')
end

local function show_rejection(conn, input, message)
    local ok, result = pcall(conn.call, conn, 'create_tool_checked', { input }, request)
    assert(not ok and tostring(result):find(message, 1, true), 'unexpected validation result: ' .. tostring(result))
    print('VALIDATION create_tool_checked ' .. json.encode(input) .. ' => ' .. tostring(result))
    local found = conn.space.tools.index.primary:get({ input.id }, request)
    assert(found == nil, 'rejected tool was written')
    print('VALIDATION tools.index.primary:get for rejected id => null')
end

local function demo_validation(conn, key)
    local input = { id = key[1], name = 'Demo jigsaw', category = 'woodworking', loan_days = 7 }
    local created = conn:call('create_tool_checked', { input }, request)
    print('VALIDATION create_tool_checked (loan_days=7) => ' .. json.encode(created))
    local tools = conn.space.tools
    local before = json.encode(tools.index.primary:get(key, request))
    assert(before == json.encode(created), 'validated tuple was not inserted')

    local rejected_id = key[1] + 1
    assert(tools.index.primary:get({ rejected_id }, request) == nil, 'demo id is already in use')
    show_rejection(conn, { id = rejected_id, category = 'woodworking', loan_days = 7 }, 'name is required')
    show_rejection(conn, { id = rejected_id, name = 'Demo jigsaw', category = 'woodworking', loan_days = 15 },
        'loan_days must be an integer from 1 to 14')

    local after = json.encode(tools.index.primary:get(key, request))
    assert(before == after, 'rejected call changed the existing tool')
    print('VALIDATION existing tool unchanged => ' .. after)
    tools:delete(key, request)
end

local function show_state(conn)
    for _, group in ipairs(seed) do
        local space = conn.space[group.space]
        local rows = space.index.primary:select({}, { iterator = 'ALL', timeout = request.timeout })
        local present = {}
        for _, tuple in ipairs(rows) do
            present[tuple[1]] = true
        end
        for _, tuple in ipairs(group.tuples) do
            assert(present[tuple[1]], 'missing seed id ' .. tuple[1] .. ' in ' .. group.space)
        end
        print(string.format('STATE %s %s', space.name, json.encode(rows)))
    end
end

local mode = arg[1] or 'demo'
assert(mode == 'demo' or mode == 'state' or mode == 'ping', 'usage: tarantool client.lua [demo|state|ping]')

local address = host .. ':' .. port
local conn = net_box.connect(address, {
    user = username,
    password = password,
    wait_connected = 5,
    connect_timeout = 5,
    fetch_schema = mode ~= 'ping',
})
assert(conn:is_connected(), 'IPROTO connection failed: ' .. tostring(conn.error))
assert(conn:ping(request), 'IPROTO PING failed')

if mode == 'demo' then
    print(string.format('IPROTO connected to %s as %s, PING OK', address, username))
    show_schema(conn)
    seed_data(conn)
    local demo_id = math.floor(clock.time() * 1000000)
    demo_crud(conn.space.members, { demo_id })
    demo_validation(conn, { demo_id })
elseif mode == 'state' then
    show_state(conn)
end

conn:close()
