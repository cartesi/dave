-- Bytes shared by the proof generators in this directory: the access-log
-- packing CartesiStateTransition reads through step's AccessLogs, the input
-- prefix of an opening, and the ABI envelope the tests decode.
local encoding = {}

-- A 32-byte big-endian word holding a nonnegative Lua integer.
function encoding.word(n)
    return string.rep("\0", 24) .. string.pack(">I8", n)
end

-- One access log, packed as step's own tests pack the emulator's logs
-- (test/AccessLogJsonParse.sol there): a word access gives the 32-byte leaf
-- that holds it, a larger read its value and then its hash, any other
-- access the hash of what it replaces. Each is followed by its sibling
-- hashes, leaf to root.
function encoding.access_log(log)
    local out = {}
    for _, access in ipairs(log.accesses) do
        if access.log2_size == 3 then
            out[#out + 1] = access.read
        elseif access.type == "read" then
            out[#out + 1] = access.read .. access.read_hash
        else
            out[#out + 1] = access.read_hash
        end
        for _, hash in ipairs(access.sibling_hashes) do
            out[#out + 1] = hash
        end
    end
    return table.concat(out)
end

-- An opening starts with its input: the length as 8 big-endian bytes, then
-- the bytes. No input is a zero length and nothing else.
function encoding.input_prefix(input)
    return string.pack(">I8", #input) .. input
end

-- Writes bytes to stdout as hex, which vm.ffi decodes back into bytes.
function encoding.write_hex(bin)
    io.write("0x", (bin:gsub(".", function(c)
        return string.format("%02x", c:byte())
    end)))
end

-- Writes abi.encode(words..., bytes proof) for the tests to decode.
function encoding.write_abi(words, proof)
    for _, word in ipairs(words) do
        assert(#word == 32, "an ABI head word is 32 bytes")
    end
    encoding.write_hex(
        table.concat(words)
            .. encoding.word(32 * (#words + 1))
            .. encoding.word(#proof)
            .. proof
            .. string.rep("\0", -#proof % 32)
    )
end

return encoding
