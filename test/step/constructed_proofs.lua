-- Proofs of transitions on machines the emulator's CLI cannot build, logged
-- with the cartesi module and packed as the proof CartesiStateTransition
-- reads. The CLI runs an image through an epoch and has no option that sets
-- a register; every machine here needs one set.
--
-- Unlike cli_proofs.lua, this file says itself which logs a position takes
-- (opening and closing below). The module is the oracle for what each log
-- holds and for the state after. Where the CLI would not log the same from a
-- stored copy of the machine, the case says so. It logs the terminal
-- closings and the accepted openings on the budget's last cycle byte for
-- byte; they are built here with the rest because the CLI exits nonzero on
-- every terminal guest but a clean halt, and one way of building these
-- vectors is less to read than two.
--
-- usage, from the Foundry project root:
--   lua test/step/constructed_proofs.lua <case> [layout]
--
-- prints abi.encode(uint256 counter, bytes32 before, bytes32 after, bytes
-- proof). With layout, the ends of the proof's first two segments follow
-- after, a segment being the input prefix or one access log.
package.path = (arg[0]:match("^(.*/)") or "./") .. "?.lua;" .. package.path
local cartesi = require "cartesi"
local encoding = require "proof_encoding"

local args = { ... }

-- Input 0 of the tests' Provider.
local input = encoding.word(0)

-- A machine with one page of RAM holding a guest, about to run it.
local function guest(program, registers)
    registers.pc = cartesi.AR_RAM_START
    local machine = cartesi.machine({
        processor = { registers = registers },
        ram = { length = 4096 },
    }, {})
    machine:write_memory(cartesi.AR_RAM_START, program)
    return machine
end

local function manual_yield(reason, payload)
    return (cartesi.HTIF_DEV_YIELD << cartesi.HTIF_DEV_SHIFT)
        | (cartesi.HTIF_YIELD_CMD_MANUAL << cartesi.HTIF_CMD_SHIFT)
        | (reason << cartesi.HTIF_REASON_SHIFT)
        | payload
end

local function is(machine, reg, value)
    return machine:read_reg(reg) == value
end

-- The first position of input 0: the input when one is given, its delivery
-- with the state before as the root to revert to, then one step.
local function opening(machine, given)
    local before = machine:get_root_hash()
    local segments = { encoding.input_prefix(given or "") }
    if given then
        segments[2] = encoding.access_log(machine:log_send_cmio_response(
            cartesi.HTIF_YIELD_REASON_ADVANCE_STATE,
            given,
            before
        ))
    end
    segments[#segments + 1] = encoding.access_log(machine:log_step_uarch())
    return 0, before, machine:get_root_hash(), segments
end

-- The last position of an mcycle: one step, then the reset. The state after
-- is the machine's own unless the caller reads another from the logs.
local function closing(machine, after_of)
    local before = machine:get_root_hash()
    local step = machine:log_step_uarch()
    local reset = machine:log_reset_uarch()
    local after = after_of and after_of(before, step, reset)
        or machine:get_root_hash()
    return cartesi.UARCH_CYCLE_MAX, before, after, {
        encoding.access_log(step),
        encoding.access_log(reset),
    }
end

-- Runs the uarch to its halt, where a closing finds it.
local function halt_uarch(machine)
    assert(
        machine:run_uarch(cartesi.UARCH_CYCLE_MAX)
            == cartesi.UARCH_BREAK_REASON_UARCH_HALTED,
        "the uarch did not halt"
    )
    return machine
end

local function uarch_is_reset(machine)
    return is(machine, "uarch_cycle", 0) and is(machine, "uarch_halt", 0)
end

-- Clears fromhost and writes x19 to tohost, which the emulator reads as a
-- halt or a yield request.
local request_program = string.pack(
    "<I4I4I4",
    0x400082b7, -- lui t0, 0x40008 (HTIF base)
    0x0002b423, -- sd zero, 8(t0) (fromhost)
    0x0132b023  -- sd x19, 0(t0) (tohost)
)

local function requested(request, break_reason)
    local machine = guest(request_program, {})
    machine:write_reg("x19", request)
    assert(machine:run(cartesi.MCYCLE_MAX) == break_reason)
    assert(math.ult(machine:read_reg("mcycle"), machine:read_reg("imcyclemax")))
    return machine
end

-- The machines an epoch cannot leave: halted, yielded for a reason that takes
-- no input, or out of cycles.
local function halted(payload)
    return function()
        local machine =
            requested((payload << 1) | 1, cartesi.BREAK_REASON_HALTED)
        assert(is(machine, "iflags_H", 1) and is(machine, "iflags_Y", 0))
        assert(machine:read_reg("htif_tohost_data") >> 1 == payload)
        return machine
    end
end

local function yielded(reason, payload)
    return function()
        local machine = requested(
            manual_yield(reason, payload),
            cartesi.BREAK_REASON_YIELDED_MANUALLY
        )
        assert(is(machine, "iflags_Y", 1) and is(machine, "iflags_H", 0))
        assert(is(machine, "htif_tohost_reason", reason))
        assert(is(machine, "htif_tohost_data", payload))
        return machine
    end
end

local thrown = yielded(cartesi.HTIF_YIELD_MANUAL_REASON_TX_EXCEPTION, 17)
-- A manual yield whose reason is none of accepted, rejected, exception.
local yielded_otherwise = yielded(9, 23)

-- A loop on a budget of three cycles.
local function out_of_cycles()
    local machine =
        guest(string.pack("<I4", 0x0000006f), { imcyclemax = 3 }) -- jal zero, 0
    assert(
        machine:run(cartesi.MCYCLE_MAX) == cartesi.BREAK_REASON_MCYCLE_OVERFLOW
    )
    assert(is(machine, "mcycle", 3))
    assert(is(machine, "iflags_H", 0) and is(machine, "iflags_Y", 0))
    return machine
end

-- At an input's first position the CLI logs the step alone on a terminal
-- machine, while the adapter requires the delivery it makes of every input,
-- here one that changes nothing.
local function terminal_opening(new)
    return function()
        local _, before, after, segments = opening(new(), input)
        assert(before ~= after)
        return 0, before, after, segments
    end
end

-- A terminal machine stays what it is across mcycles: the closing changes
-- nothing but the uarch, which goes back to its reset state.
local function terminal_closing(new)
    return function()
        local machine = new()
        local terminal_hash = machine:get_root_hash()
        local counter, before, after, segments = closing(halt_uarch(machine))
        assert(before ~= after and after == terminal_hash)
        assert(uarch_is_reset(machine))
        return counter, before, after, segments
    end
end

-- Clears fromhost, yields x19, then yields x20 each time it resumes. With
-- imcyclemax at the x19 yield's mcycle, that yield executes on the input
-- budget's last cycle.
local budget_seam_program = string.pack(
    "<I4I4I4I4I4",
    0x400082b7, -- lui t0, 0x40008 (HTIF base)
    0x0002b423, -- sd zero, 8(t0) (fromhost)
    0x0132b023, -- sd x19, 0(t0) (tohost)
    0x0142b023, -- sd x20, 0(t0) (tohost)
    0xffdff06f  -- j -4
)

local function budget_seam(mcycle_start, x20_reason)
    local machine = guest(budget_seam_program, {
        mcycle = mcycle_start,
        imcyclemax = mcycle_start + 3,
    })
    local accepted = cartesi.HTIF_YIELD_MANUAL_REASON_RX_ACCEPTED
    machine:write_reg("x19", manual_yield(accepted, 0))
    machine:write_reg("x20", manual_yield(x20_reason, 0))
    machine:run(cartesi.MCYCLE_MAX)
    assert(is(machine, "iflags_Y", 1), "the guest did not yield")
    assert(is(machine, "htif_tohost_reason", accepted))
    assert(is(machine, "mcycle", machine:read_reg("imcyclemax")))
    return machine
end

-- A machine with no guest and an accepted yield pending, written register by
-- register. halt also sets the halt flag.
local function written_yield(halt)
    local machine = cartesi.machine({ ram = { length = 4096 } }, {})
    if halt then
        machine:write_reg("iflags_H", 1)
    end
    machine:write_reg("iflags_Y", 1)
    machine:write_reg("htif_tohost_dev", cartesi.HTIF_DEV_YIELD)
    machine:write_reg("htif_tohost_cmd", cartesi.HTIF_YIELD_CMD_MANUAL)
    machine:write_reg(
        "htif_tohost_reason",
        cartesi.HTIF_YIELD_MANUAL_REASON_RX_ACCEPTED
    )
    return machine
end

-- An opening on a pending accepted yield. With an input, its delivery must
-- reach the state: the same machine stepped without one ends elsewhere.
local function pending_yield_opening(new, given)
    return function()
        local machine = new()
        local counter, before, after, segments = opening(machine, given)
        if given then
            local idle = new()
            idle:log_step_uarch()
            assert(
                idle:get_root_hash() ~= after,
                "delivery must change the state after the opening"
            )
        end
        return counter, before, after, segments
    end
end

local function accepted_seam(mcycle_start)
    return function()
        return budget_seam(
            mcycle_start,
            cartesi.HTIF_YIELD_MANUAL_REASON_RX_ACCEPTED
        )
    end
end

local cases = {
    ["terminal-halt-zero-opening"] = terminal_opening(halted(0)),
    ["terminal-halt-nonzero-opening"] = terminal_opening(halted(7)),
    ["terminal-exception-opening"] = terminal_opening(thrown),
    ["terminal-manual-other-opening"] = terminal_opening(yielded_otherwise),
    ["terminal-mcycle-overflow-opening"] = terminal_opening(out_of_cycles),

    ["terminal-halt-zero-closing"] = terminal_closing(halted(0)),
    ["terminal-exception-closing"] = terminal_closing(thrown),
    ["terminal-manual-other-closing"] = terminal_closing(yielded_otherwise),
    ["terminal-mcycle-overflow-closing"] = terminal_closing(out_of_cycles),

    -- A uarch at its last cycle that has not halted, which no run reaches:
    -- the step is refused for the cycle count, and the reset still happens.
    -- The CLI refuses the machine: its uarch is not reset.
    ["uarch-cycle-overflow-closing"] = function()
        local machine = written_yield(false)
        local reset_hash = machine:get_root_hash()
        machine:write_reg("uarch_cycle", cartesi.UARCH_CYCLE_MAX)
        assert(is(machine, "uarch_halt", 0))
        local counter, before, after, segments = closing(machine)
        assert(before ~= reset_hash and after == reset_hash)
        assert(uarch_is_reset(machine))
        return counter, before, after, segments
    end,

    -- An accepted yield on the budget's last cycle still takes the next
    -- input: mcycle and imcyclemax are preset to put the yield there.
    ["budget-seam-accepted-opening"] =
        pending_yield_opening(accepted_seam(0), input),
    ["budget-seam-accepted-opening-without-input"] =
        pending_yield_opening(accepted_seam(0), nil),
    -- The same with the budget ending at the last mcycle there is.
    ["budget-seam-accepted-opening-saturated"] =
        pending_yield_opening(accepted_seam(cartesi.MCYCLE_MAX - 3), input),

    -- Halted with an accepted yield pending, which no run reaches but a
    -- template can hold. The step delivers to it; the CLI does not.
    ["halted-accepted-opening"] = pending_yield_opening(
        function() return written_yield(true) end,
        input
    ),

    -- A rejection on the budget's last cycle still reverts. The budget is
    -- shrunk after the delivery, which renews it, to put the rejection there:
    -- a write between two steps of an epoch, which the CLI runs whole.
    ["budget-seam-rejected-closing"] = function()
        local machine =
            budget_seam(0, cartesi.HTIF_YIELD_MANUAL_REASON_RX_REJECTED)
        local revert_hash = machine:get_root_hash()
        machine:send_cmio_response(
            cartesi.HTIF_YIELD_REASON_ADVANCE_STATE,
            input,
            revert_hash
        )
        machine:write_reg("imcyclemax", machine:read_reg("mcycle") + 1)
        halt_uarch(machine)
        assert(is(
            machine,
            "htif_tohost_reason",
            cartesi.HTIF_YIELD_MANUAL_REASON_RX_REJECTED
        ))
        assert(is(machine, "mcycle", machine:read_reg("imcyclemax")))
        -- The reset puts the revert root in the proof's state only: the
        -- emulator's machine keeps its own, so read the state after from
        -- the logs.
        local counter, before, after, segments = closing(
            machine,
            function(before, step, reset)
                local stepped = machine:verify_step_uarch(before, step)
                assert(stepped == before, "a halted uarch steps to itself")
                return machine:verify_reset_uarch(stepped, reset)
            end
        )
        assert(after == revert_hash, "the reset must revert to the root given")
        return counter, before, after, segments
    end,
}

local case = assert(cases[args[1]], "unknown case")
local counter, before, after, segments = case()

local words = { encoding.word(counter), before, after }
if args[2] == "layout" then
    words[4] = encoding.word(#segments[1])
    words[5] = encoding.word(#segments[1] + #segments[2])
end
encoding.write_abi(words, table.concat(segments))
