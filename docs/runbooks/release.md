# Release and live deployment: the order

The order of one release of this repository, and of a broadcast on a live
chain when one follows it. The order is forced, not chosen, by three
things:

- CI attaches the release's archives to a GitHub release that already
  exists. `publish-contracts` in `.github/workflows/build.yml` uploads; it
  does not create a release.
- GitHub's immutable releases are on for this repository (as of 2026-12;
  read the setting with `gh api repos/{owner}/{repo}/immutable-releases`):
  a published release takes no change to its assets and its tag cannot
  move, so the archives have to be there while the release is still a
  draft.
- `script/deploy.sh` refuses a live broadcast unless the build computes the
  addresses of a release, and it reads them from the published
  deployment-addresses archive (build-system.md, "Deployment generations").

The steps also rely on two repository rules, as of 2026-12 (read them with
`gh api repos/{owner}/{repo}/rulesets`): only a repository admin can create,
move or delete a `v*` tag, and `main` merges by rebase and requires the
`required` check.

## Steps

`<tag>` is the tag, for example `v3.0.0-beta.2`, and `<version>` is the tag
without its `v`.

1. **The release pull request.** One commit that retitles the changelog's
   `Unreleased` section to `<tag>`. The entries under it already say what
   moved (AGENTS.md, "Consumers"); this is the last reading of them. Merge
   it. The tag goes on that commit of `main`, so the tagged tree names
   itself.

2. **The signed tag**, by an admin:

   ```bash
   git tag -s <tag> -m "Release <tag>" <commit>
   git push origin <tag>
   ```

   The push starts the workflow.

3. **A draft release, at once.** The upload job needs it and the workflow
   is already running:

   ```bash
   gh release create <tag> --verify-tag --draft --prerelease \
       --title <tag> --notes-file <notes>
   ```

   Drop `--prerelease` for a final release. `--verify-tag` stops if the tag
   is not on the remote, so the release is of the signed tag. If the
   workflow reached the upload before the draft existed, that job fails;
   run it again once the draft is there.

4. **CI attaches the archives.** On the tag, `prt-contracts` and
   `release-contracts` run, and then `publish-contracts` uploads three
   files to the draft: `cartesi-prt-contracts-<version>-artifacts.tar.gz`,
   `-deployment-addresses.tar.gz` (Ethereum and Sepolia) and
   `-deployment-addresses-experimental.tar.gz`. `gh release upload <tag>`
   finds a draft by its tag name: it looks for a published release and for
   a draft with that pending tag, and takes either (read in the CLI's
   source at v2.106.1; the first release from this layout is its first run
   here). Check that the three are there:

   ```bash
   gh release view <tag> --json isDraft,assets
   ```

5. **Publish.**

   ```bash
   gh release edit <tag> --draft=false
   ```

   Until here the release is a draft and can be deleted. With immutable
   releases on, nothing about it changes after this: a wrong archive is a
   new tag, not a fix, and a later run of the tag's workflow fails at the
   upload, because `--clobber` deletes an asset before it replaces it.

6. **Broadcast, on a chain that is going to be used.** Not a step every
   release takes: every published address is computed, so the release, and
   a consumer's release on it, need no code on a chain. The contracts are
   broadcast where someone is going to use them: on Sepolia when a consumer
   is to be deployed there, and on Ethereum for a release meant for it.
   From a clean checkout of the tag with its dependencies installed
   (`just install-deps`), and with the published archive extracted outside
   that checkout:

   ```bash
   gh release download <tag> --dir <dir> \
       --pattern '*-deployment-addresses.tar.gz'
   tar -xzf <dir>/cartesi-prt-contracts-<version>-deployment-addresses.tar.gz \
       -C <dir>
   PRT_RELEASE_ADDRESSES=<dir>/deployments ./script/deploy-testnets.sh \
       --rpc-url <url> <wallet options> --broadcast
   ```

   `./script/deploy-mainnets.sh` is the same for Ethereum. The script first
   computes this build's addresses with nothing sent, and sends only if
   they are the archive's. Two things go around that comparison, so neither
   belongs in a release's broadcast: a `forge script` run by hand, and a
   reference that is not the published archive. An experimental chain is
   broadcast one at a time, `./script/deploy.sh --chain-id <id>`, with the
   experimental archive as the reference; `script/deploy-experimental.sh`
   passes one set of arguments to all six, so it cannot give each its own
   RPC.

   If a run stops midway, run the same command with `--start-fresh` beside
   `--broadcast`, once any transaction it left pending has landed: the
   script deploys only where an address has no code, so it sends what is
   missing. Without `--start-fresh` Forge refuses to broadcast over a run
   that did not finish. `--resume` is refused by the script, because Forge
   would send what the earlier run saved, whatever this build is.
   For verification on an explorer, `--verify` goes with the broadcast: a
   second run sends nothing and so verifies nothing, and a later
   verification is `forge verify-contract` for each address (Forge takes
   that command up to its request to the verifier; none has been run
   against an explorer from this layout).

7. **Read the chain.** Each address in the archive has code there:

   ```bash
   cast code "$(cat <dir>/deployments/<chain-id>/<Contract>.txt)" \
       --rpc-url <url>
   ```

   That is the whole of the check today. The fuller ones, which compare
   what is deployed with the release, are still owed (todo.md).

8. **A consumer's release follows step 5, not the broadcast.**
   rollups-contracts moves its pin from a revision to `<tag>` and releases,
   and a validator client follows it (build-system.md, "A change that
   crosses the pin"). That takes the published tag and its archives, and
   nothing on a chain. What waits for steps 6 and 7 is a consumer's
   deployment on that chain: one that binds to this deployment cannot
   deploy there before the factory has code.
