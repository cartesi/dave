-- The installed emulator's value of each constant named on the command line,
-- for the test that holds step's EmulatorConstants to it.
--
-- usage, from the Foundry project root:
--   lua test/step/emulator_constants.lua <name>...
--
-- A name is a constant as cartesi-machine --dump-constants prints it, without
-- the CARTESI_ prefix. Two kinds are not in that dump, which holds integers
-- and printable strings, and come from the cartesi module instead:
--   reg:<register>              the address of a machine register
--   UARCH_PRISTINE_STATE_HASH   a 32-byte hash
--
-- prints abi.encode(uint256[]), one value per name, in order.
package.path = (arg[0]:match("^(.*/)") or "./") .. "?.lua;" .. package.path
local cartesi = require "cartesi"
local encoding = require "proof_encoding"

local dumped = {}
do
    local pipe <close> = assert(io.popen("cartesi-machine --dump-constants"))
    for line in pipe:lines() do
        local name, value = line:match "^CARTESI_([%w_]+)=(.*)$"
        if name then
            dumped[name] = value
        end
    end
end

local words = {}
for i, name in ipairs { ... } do
    local register = name:match "^reg:(.+)$"
    if register then
        words[i] = encoding.word(cartesi.machine:get_reg_address(register))
    elseif name == "UARCH_PRISTINE_STATE_HASH" then
        words[i] = cartesi.UARCH_PRISTINE_STATE_HASH
    else
        local value = assert(dumped[name], "not in the dump: " .. name)
        words[i] = encoding.word(
            assert(math.tointeger(tonumber(value)), "not an integer: " .. name)
        )
    end
    assert(#words[i] == 32)
end

encoding.write_hex(
    encoding.word(32) .. encoding.word(#words) .. table.concat(words)
)
