-- One state transition of an epoch on the yield image, logged by the
-- emulator's own CLI (cartesi-machine --log-state-transition) and packed as
-- the proof CartesiStateTransition reads. The CLI call carries the epoch
-- rule: nothing here decides what the transition at a position is. The test
-- names the position and hands the adapter the counter it stands for.
--
-- usage, from the Foundry project root:
--   lua test/step/cli_proofs.lua <input> <mcycle> <ucycle> <n> [layout]
--       the epoch has inputs 0..n-1; input i is the 32-byte word i, doubled
--       once per bit of i (the tests' Provider builds the same bytes)
--   lua test/step/cli_proofs.lua <input> <mcycle> <ucycle> sparse <index>
--       the epoch's only input is the 32-byte word <index>, at that offset;
--       the offsets before it are skipped, not run
--   lua test/step/cli_proofs.lua <input> <mcycle> <ucycle> sized <b0>,<b1>,...
--       input i is <bi> bytes of 0xff
--   lua test/step/cli_proofs.lua first-input-mcycles
--       the mcycles the image runs on input 0 up to and including its yield
--
-- prints abi.encode(bytes32 before, bytes32 after, bytes proof). With layout,
-- abi.encode(before, after, uint256 end1, uint256 end2, proof): the ends of
-- the proof's first two segments, a segment being the input prefix or one
-- access log. first-input-mcycles prints abi.encode(uint256).
package.path = (arg[0]:match("^(.*/)") or "./") .. "?.lua;" .. package.path
local encoding = require "proof_encoding"

local image = "../../test/programs/yield/machine-image"
local args = { ... }

local function integer(text)
    -- In parentheses: assert also returns its message.
    return (assert(math.tointeger(tonumber(text)), "expected an integer"))
end

-- A scratch directory, removed when its variable goes out of scope.
local function scratch()
    local pipe <close> = assert(io.popen("mktemp -d"))
    local path = assert(pipe:read "l", "mktemp failed")
    -- The path goes into shell commands unquoted, rm -rf among them.
    assert(path:match "^[%w%._/-]+$", "unexpected scratch path: " .. path)
    return setmetatable({ path = path }, {
        __close = function() os.execute("rm -rf " .. path) end,
    })
end

-- Runs the CLI to the transition at a position of the epoch whose inputs
-- start at offset first_offset. Returns the root hashes around the
-- transition, the CLI's proof table and its output.
local function transition(inputs, first_offset, input, mcycle, ucycle)
    local dir <close> = scratch()
    local function file(name, data)
        local f <close> =
            assert(io.open(dir.path .. "/" .. name, data and "wb" or "rb"))
        return data and assert(f:write(data)) or f:read "a"
    end
    for i, bytes in ipairs(inputs) do
        file("input-" .. (i - 1) .. ".bin", bytes)
    end
    -- The yield image rejects every input, so the CLI needs a way back to
    -- the state before it: by default it forks a remote machine, which
    -- --remote-spawn provides and --remote-shutdown stops at exit.
    local ok = os.execute(string.format(
        "cartesi-machine --remote-spawn --remote-shutdown --load=%s"
            .. " --cmio-advance-state=input:%s/input-%%i.bin,"
            .. "input_file_index_begin:0,input_file_index_end:%d,"
            .. "begin_epoch:%s,next_input_offset:%d"
            .. " --log-state-transition=epoch_input_offset:%d,"
            .. "input_mcycle_offset:%d,uarch_cycle:%d,filename:%s/proof.lua,"
            .. "state_hash_before:%s/before,state_hash_after:%s/after"
            .. " >%s/log 2>&1",
        image, dir.path, #inputs, tostring(first_offset == 0), first_offset,
        input, mcycle, ucycle, dir.path, dir.path, dir.path, dir.path
    ))
    local log = file "log"
    assert(ok, "cartesi-machine failed:\n" .. log)
    return file "before", file "after", dofile(dir.path .. "/proof.lua"), log
end

if args[1] == "first-input-mcycles" then
    -- The CLI prints the machine's mcycle at each yield. Any position past
    -- input 0's yield makes it run the input to that yield.
    local _, _, _, log = transition({ encoding.word(0) }, 0, 0, 1 << 47, 0)
    local start, yield =
        log:match "Cycles: (%d+).-Before input 0.-Cycles: (%d+)"
    assert(start, "no yield cycles in the CLI output:\n" .. log)
    encoding.write_hex(encoding.word(integer(yield) - integer(start)))
    return
end

local input, mcycle, ucycle =
    integer(args[1]), integer(args[2]), integer(args[3])
local inputs, first_offset = {}, 0
if args[4] == "sparse" then
    first_offset = integer(args[5])
    inputs[1] = encoding.word(first_offset)
elseif args[4] == "sized" then
    for size in (args[5] or ""):gmatch "%d+" do
        inputs[#inputs + 1] = string.rep("\xff", integer(size))
    end
else
    for i = 0, integer(args[4]) - 1 do
        local bytes, bits = encoding.word(i), i
        while bits ~= 0 do
            bytes, bits = bytes .. bytes, bits >> 1
        end
        inputs[i + 1] = bytes
    end
end

local before, after, proof =
    transition(inputs, first_offset, input, mcycle, ucycle)

local segments = {}
-- The adapter reads the input ahead of the access logs at an input's first
-- position, and only there.
if mcycle == 0 and ucycle == 0 then
    local bytes = inputs[input - first_offset + 1]
    -- The CLI logs no delivery once the machine has halted or thrown, while
    -- the adapter requires one whenever the input exists. The yield image
    -- never gets there; fail here rather than print a proof short of a log.
    assert(
        (bytes ~= nil) == (proof.send_cmio_log ~= nil),
        "the CLI's proof and the epoch disagree on an input at this offset"
    )
    segments[1] = encoding.input_prefix(bytes or "")
end
for _, key in ipairs { "send_cmio_log", "step_log", "reset_uarch_log" } do
    if proof[key] then
        segments[#segments + 1] = encoding.access_log(proof[key])
    end
end

local words = { before, after }
if args[5] == "layout" then
    words[3] = encoding.word(#segments[1])
    words[4] = encoding.word(#segments[1] + #segments[2])
end
encoding.write_abi(words, table.concat(segments))
