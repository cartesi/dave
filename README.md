# Dave

Dave is a permissionless, interactive fraud-proof system. This repository
holds its dispute game, Permissionless Refereed Tournaments (PRT):

* the Solidity dispute contracts;
* their Foundry tests, which take state-transition proofs from the Cartesi
  Machine emulator;
* the deployment scripts and the canonical parameter table;
* the documents that specify the implemented game and argue its constants.

The consensus contracts that start a tournament for an application, and the
validator node that plays one, are separate projects. The consensus
contracts (rollups-contracts) pin a release of this repository; the node
pins a rollups-contracts release and gets this repository's through it.

---

## What's in a name

Our fraud-proof system is called _Dave_.
Just Dave.
It's neither an acronym nor an abbreviation, but a name.
Like most names, it should be written in lower case with an initial capital, that is, "Dave".

Dave is permissionless.
This means anyone can participate in the consensus.
Since anyone can participate, there's the possibility of Sybil attacks, where an attacker can generate an army of fake personas and try to shift the consensus in their favour.

Dave targets one-of-N security: under the protocol's stated correctness,
clock, and censorship assumptions, one correct validator can prevent an
incorrect result. It does not matter how many other validators are adversarial.
The implemented PRT guarantees, assumptions, and non-claims are documented in
the [dispute-game specification](docs/dispute-game.md#security-statement-and-assumptions).

Dave is inspired by the David vs. Goliath archetype.


---

## Execution Environment

Dave uses the [Cartesi Machine](https://github.com/cartesi/machine-emulator) as its execution environment.
The Cartesi Machine is a RISC-V emulator.
Its onchain implementation can be found [here](https://github.com/cartesi/machine-solidity-step).
The Cartesi Machine state-transition function is implemented in two layers: the big-machine and the micro-architecture.
The former implements the RV64GC ISA, while the latter implements the much smaller RV64I ISA.
Using a technique called _machine swapping_ and leveraging good compilers, we implement in Solidity only the micro-architecture's state-transition function, while the execution environment can support a much larger set of extensions.

Nevertheless, Dave was designed to be agnostic on its execution environment.
As long as one can provide a self-contained state-transition function, Dave will work.


---

## Algorithms

### Permissionless Refereed Tournaments

The first implementation of Dave is based on the Permissionless Refereed Tournaments (PRT) primitive.
The paper can be found [here](https://arxiv.org/abs/2212.12439).
Under the paper's model, maximum delay and defender expense grow
logarithmically with the number of Sybils, while validator hardware and bond
requirements remain bounded. This repository implements a related recursive
tournament variant; its local bounds and executable evidence do not yet amount
to a general recursive attacker-versus-correct delay theorem. See the
[implemented delay model](docs/dispute-game.md#delay-work-and-bracket-shape)
before applying the paper's asymptotic claim to a deployment.


### Dave fraud-proof algorithm

Although delay grows logarithmically in the Permissionless Refereed Tournaments (PRT) algorithm, the constant multiplying this logarithm is high, harming its liveness.

The second implementation of Dave will be based on the eponymous Dave algorithm, which improves the liveness of PRT, while maintaining its attractive security and decentralization properties.
We've published our initial research [here](https://arxiv.org/abs/2411.05463), and presented our findings at Devcon 24 [here](https://youtu.be/dI_3neyXVl0).


---

## The contracts

The tournament factory instantiates root and inner tournament clones, which
asynchronously pair commitments and eventually produce a result.

- **Permissionless participation**: anyone can join, progress, resolve, and
  clean up tournaments, subject to bonds, clocks, and valid proofs.
- **Sybil resistance**: every joined commitment posts a tournament-level bond.
  The intended clock and refund bounds limit adversarial delay and resource
  cost; these are security properties that require analysis and tests.
- **Recursive disputes**: non-leaf matches create linked inner tournaments;
  leaf matches resolve one state transition on-chain.

This code is security-critical. Read [AGENTS.md](AGENTS.md) before changing
it, and use the [dispute-game document](docs/dispute-game.md) for the
implemented protocol and its assumptions. Internal reviews are preserved under
[docs/reviews/](docs/reviews/README.md); they are records of their date, not
current specifications or third-party assurance.

### Using the contracts

A Foundry project takes this repository as a Soldeer git dependency, pinned
to a release tag. The [build system document](docs/build-system.md#why-the-project-is-at-the-root)
has what a consumer writes, the remappings included, and how it computes a
release's addresses. On a live network the contracts are deployed from a
release of this repository (`script/deploy.sh` through its per-chain
wrappers), and a consumer is expected to bind to that deployment, not to
broadcast its own build; the same document says why ("Deployment
generations"). Each release publishes its contract artifacts and its
deployment addresses as assets; [CHANGELOG.md](CHANGELOG.md) says what
moved.


---

## Building and testing

**Dependencies:**

- git, just, curl, sha256sum, and jq
- [Foundry](https://github.com/foundry-rs/foundry)
- The [Cartesi Machine](https://github.com/cartesi/machine-emulator) emulator,
  installed: its `cartesi-machine` and `cartesi-machine-stored-hash`
  executables and its `cartesi` Lua module.
  It is a test tool here; the suites replay the proofs it logs
- Lua 5.4 and luacheck
- A C compiler (invoked as `gcc`), GNU make, pkg-config, and a `lua5.4`
  executable, only for the geometry benchmark
  ([script/measure_constants/](script/measure_constants/README.md))

**Setup:**

```bash
just setup    # Solidity dependencies and the yield machine image
just doctor   # diagnose a checkout; every missing piece prints its fix
```

**Checks:**

```bash
just check    # the pre-commit gate, and what CI runs
```

`just check` runs the format check, the license header check, the check on
how test code reads the block number, the Lua lint, the build tooling tests,
and every suite. `just --list` shows the focused recipes, and
[docs/build-system.md](docs/build-system.md) says how the pieces are wired.


---

## Documentation

The knowledge base lives in [docs/](docs/) - start with
[docs/README.md](docs/README.md). It covers the implemented game
([dispute-game](docs/dispute-game.md)), the commitment construction
([computation-hash](docs/computation-hash.md)), the reasoning behind the
clocks and constants ([dimensioning](docs/dimensioning.md)), the refund
accounting, the tests, and the build system. Agent-facing context and repo
conventions are in [AGENTS.md](AGENTS.md).

---

## Contributing

Thank you for your interest in Cartesi!
Head over to our [Contributing Guidelines](CONTRIBUTING.md) for instructions on how to sign our Contributors Agreement and get started with Cartesi!

Please note we have a [Code of Conduct](CODE_OF_CONDUCT.md), please follow it in all your interactions with the project.

---

## License

The repository and all contributions are licensed under [APACHE 2.0](https://www.apache.org/licenses/LICENSE-2.0).
Please review our [LICENSE](LICENSE) file.

---

<div align="center">
  <a href="https://cartesi.io"><img alt="Dave" src=".github/assets/dave-img.jpeg" width=600></a>
  <br />
  <h3><a href="https://github.com/cartesi/dave">Dave</a>.</h3>
</div>
