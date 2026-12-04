require "setup_path"

local env = require "test_env"

-- Main Execution
env.spawn_blockchain { env.sample_inputs[1] }
local first_epoch = assert(env.reader:read_epochs_sealed()[1])
assert(first_epoch.input_upper_bound == 0) -- there's no input for epoch 0!

-- Add 3 inputs to epoch 1
env.sender:tx_add_inputs { env.sample_inputs[1], env.sample_inputs[1], env.sample_inputs[1] }

-- Spawn Dave node
env.spawn_node()

-- advance such that epoch 0 is finished
local sealed_epoch = env.roll_epoch()

-- epoch 1: the closing slot (final ustep + ureset) of an idle big cycle,
-- reached through idle-churn territory, long after input 0 finished. With
-- no kills the eager sybil takes the dispute to that one leaf match, and
-- run_steered_epoch requires it sealed there and resolved by a STEP proof,
-- not a timeout.
env.run_steered_epoch(sealed_epoch, (1 << 44) - 1,
    { env.sample_inputs[1], env.sample_inputs[1], env.sample_inputs[1] })
