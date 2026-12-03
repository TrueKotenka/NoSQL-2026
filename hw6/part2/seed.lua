local M = {}

local members = {
    {1, 'Ava Brooks'},
    {2, 'Ben Ortiz'},
    {3, 'Chloe Park'},
    {4, 'Dan Silva'},
    {5, 'Emma Reed'},
    {6, 'Finn Chen'},
    {7, 'Grace Khan'},
    {8, 'Hugo Rossi'},
}

local tools = {
    {101, 'Cordless Drill', 'woodworking', 7},
    {102, 'Jigsaw', 'woodworking', 7},
    {103, 'Digital Multimeter', 'electronics', 5},
    {104, 'Hex Key Set', 'hand-tools', 14},
    {105, 'Orbital Sander', 'woodworking', 5},
    {106, 'Soldering Iron', 'electronics', 3},
    {107, 'Torque Wrench', 'hand-tools', 7},
    {108, 'Heat Gun', 'electronics', 5},
    {109, 'Bench Vise', 'metalworking', 5},
    {110, 'Rivet Gun', 'metalworking', 7},
}

local loans = {
    {1001, 1, 101, 3},
    {1002, 1, 102, 5},
    {1003, 2, 103, 4},
    {1004, 3, 104, 7},
    {1005, 4, 105, 2},
    {1006, 5, 107, 6},
}

local function insert_missing(space, rows)
    for _, row in ipairs(rows) do
        if space:get(row[1]) == nil then
            space:insert(row)
        end
    end
end

function M.load()
    local marker = 'demo_data_loaded'
    if box.space.workshop_meta:get(marker) ~= nil then
        return
    end

    -- Each engine commits its own writes. A partial first run can safely resume.
    insert_missing(box.space.members, members)
    insert_missing(box.space.tools, tools)
    insert_missing(box.space.loans, loans)
    box.space.workshop_meta:insert({marker})
end

return M
