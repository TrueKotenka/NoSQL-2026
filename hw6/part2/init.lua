local fio = require('fio')
local source_dir = fio.dirname(fio.abspath(arg[0]))
package.path = source_dir .. '/?.lua;' .. package.path

local schema = require('schema')
local seed = require('seed')
local api = require('api')

box.cfg({wal_mode = 'write'})
schema.init()
seed.load()

local host = os.getenv('HTTP_HOST') or '0.0.0.0'
local port = tonumber(os.getenv('HTTP_PORT') or '8080')
assert(port and port % 1 == 0 and port >= 1 and port <= 65535, 'invalid HTTP_PORT')
api.start(host, port)
