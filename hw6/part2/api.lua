local http = require('http.server')
local json = require('json')
local log = require('log')
local logic = require('logic')
local schema = require('schema')

local M = {}

local function json_response(status, payload)
    return {
        status = status,
        headers = {['content-type'] = 'application/json; charset=utf-8'},
        body = json.encode(payload),
    }
end

local function failure(status, message)
    return json_response(status, {error = message})
end

local function respond(result, status, message)
    if status then
        return failure(status, message)
    end
    return json_response(200, result)
end

local function read_body(request)
    local raw = request:read()
    if type(raw) ~= 'string' or raw:match('^%s*{') == nil then
        return nil
    end
    local ok, data = pcall(json.decode, raw)
    if ok and type(data) == 'table' then
        return data
    end
end

local function route(server, method, path, handler)
    server:route({method = method, path = path}, function(request)
        local ok, response = pcall(handler, request)
        if not ok then
            log.error('%s %s failed: %s', method, path, tostring(response))
            return failure(500, 'internal server error')
        end
        return response
    end)
end

local function with_id(handler)
    return function(request)
        local id = logic.parse_id(request:stash('id'))
        if not id then
            return failure(400, 'id must be a positive integer')
        end
        return handler(request, id)
    end
end

local function add_resource_routes(server, resource)
    local path = '/' .. resource
    local item_path = path .. '/:id'

    route(server, 'GET', path, function(request)
        local category
        if resource == 'tools' then
            category = request:query_param('category')
        end
        return respond(logic.list(resource, request:query_param('limit'), category))
    end)

    route(server, 'POST', path, function(request)
        local data = read_body(request)
        if not data then
            return failure(400, 'expected a JSON object')
        end
        local result, status, message = logic.create(resource, data)
        if status then
            return failure(status, message)
        end
        local response = json_response(201, result)
        response.headers.location = ('%s/%.0f'):format(path, tonumber(result.id))
        return response
    end)

    route(server, 'GET', item_path, with_id(function(_, id)
        return respond(logic.get(resource, id))
    end))

    route(server, 'PUT', item_path, with_id(function(request, id)
        local data = read_body(request)
        if not data then
            return failure(400, 'expected a JSON object')
        end
        return respond(logic.update(resource, id, data))
    end))

    route(server, 'DELETE', item_path, with_id(function(_, id)
        local _, status, message = logic.delete(resource, id)
        if status then
            return failure(status, message)
        end
        return {status = 204, headers = {}, body = ''}
    end))
end

function M.start(host, port)
    local server = http.new(host, port)
    route(server, 'GET', '/health', function()
        return json_response(200, {status = 'ok'})
    end)
    route(server, 'GET', '/schema', function()
        return json_response(200, schema.describe())
    end)
    for _, resource in ipairs({'members', 'tools', 'loans'}) do
        add_resource_routes(server, resource)
    end
    route(server, 'GET', '/members/:id/loans', with_id(function(request, id)
        return respond(logic.member_loans(id, request:query_param('limit')))
    end))
    assert(server:start())
    return server
end

return M
