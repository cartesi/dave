#!/usr/bin/env bash
# Fail unless every tracked Solidity file declares its license exactly once,
# as the plain SPDX identifier "Apache-2.0". The compiler copies the text after
# "SPDX-License-Identifier:" verbatim into the contract metadata, so anything
# else there (a suffix, a typo) makes the metadata name no valid license.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

expected='// SPDX-License-Identifier: Apache-2.0'
status=0
while IFS= read -r -d '' file; do
    found="$(grep -F 'SPDX-License-Identifier:' -- "$file" || true)"
    if [ "$found" != "$expected" ]; then
        printf '%s: expected "%s", found:\n%s\n' "$file" "$expected" "${found:-(no SPDX line)}" >&2
        status=1
    fi
done < <(git ls-files -z -- '*.sol')
exit "$status"
