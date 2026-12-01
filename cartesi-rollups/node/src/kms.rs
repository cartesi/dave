// (c) Cartesi and individual authors (see AUTHORS)
// SPDX-License-Identifier: Apache-2.0 (see LICENSE)

use alloy::{primitives::ChainId, signers::aws::AwsSigner};
use anyhow::ensure;
use aws_config::{BehaviorVersion, Region, timeout::TimeoutConfig};
use aws_sdk_kms::Client;

use crate::provider::REQUEST_TIMEOUT;

/// A signer over an existing KMS key; `Some(chain_id)` makes its
/// signatures EIP-155.
pub async fn kms_signer(
    key_id: String,
    chain_id: ChainId,
    region: Option<&str>,
    endpoint_url: Option<&str>,
) -> anyhow::Result<AwsSigner> {
    let client = client(region, endpoint_url).await?;
    Ok(AwsSigner::new(client, key_id, Some(chain_id)).await?)
}

/// The SDK resolves the region and endpoint as for any AWS client (the
/// environment, the profile, instance metadata, FIPS, the region's
/// partition); `region` and `endpoint_url` override it.
async fn client(region: Option<&str>, endpoint_url: Option<&str>) -> anyhow::Result<Client> {
    let mut config = aws_config::defaults(BehaviorVersion::latest());
    // LocalStack accepts fake credentials but still requires signed
    // requests. Production builds retain the default AWS credential chain.
    #[cfg(test)]
    {
        config = config.test_credentials();
    }
    if let Some(region) = region {
        config = config.region(Region::new(region.to_owned()));
    }
    if let Some(endpoint_url) = endpoint_url {
        config = config.endpoint_url(endpoint_url);
    }
    // The SDK bounds only the connect by default, so a KMS endpoint that
    // accepts a call and never answers would park the manager's tick in
    // `sign` with nothing logged. Bounded like one RPC attempt, the tick
    // fails instead, and the paging rule reports it if it persists.
    let config = config
        .timeout_config(
            TimeoutConfig::builder()
                .operation_timeout(REQUEST_TIMEOUT)
                .build(),
        )
        .load()
        .await;
    // Requests are signed for a region, so none goes out without one.
    ensure!(
        config.region().is_some(),
        "no AWS region resolved: pass --aws-region, or set AWS_REGION or the profile's region"
    );
    Ok(Client::new(&config))
}

#[cfg(test)]
mod tests {
    use alloy::{
        network::{NetworkTransactionBuilder, TransactionBuilder},
        primitives::Address,
        rpc::types::TransactionRequest,
    };
    use alloy_chains::NamedChain;
    use aws_sdk_kms::types::{KeySpec, KeyUsageType};
    use testcontainers_modules::{
        localstack::LocalStack,
        testcontainers::{ImageExt, runners::AsyncRunner},
    };

    use super::*;
    use crate::provider::SignerSource;

    /// The node's KMS wiring, from a key id to the wallet the lane signs
    /// with, signs a transaction that recovers to the wallet's address.
    #[tokio::test]
    #[ignore = "needs docker (LocalStack); run `just test-kms`"]
    async fn a_kms_wallet_signs_a_recoverable_transaction() {
        // Dropping the container removes it, on a panic too.
        let localstack = LocalStack::default()
            .with_env_var("SERVICES", "kms")
            .with_tag("4.1.1")
            .start()
            .await
            .unwrap();
        let endpoint = format!(
            "http://{}:{}",
            localstack.get_host().await.unwrap(),
            localstack.get_host_port_ipv4(4566).await.unwrap()
        );
        let region = "us-east-1";
        let key_id = client(Some(region), Some(&endpoint))
            .await
            .unwrap()
            .create_key()
            .key_usage(KeyUsageType::SignVerify)
            .key_spec(KeySpec::EccSecgP256K1)
            .send()
            .await
            .unwrap()
            .key_metadata
            .unwrap()
            .key_id;

        let chain = NamedChain::AnvilHardhat;
        let (address, wallet) = SignerSource::Kms {
            key_id,
            region: Some(region.to_owned()),
            endpoint: Some(endpoint),
        }
        .into_wallet(chain)
        .await
        .unwrap();
        let envelope = TransactionRequest::default()
            .with_to(Address::repeat_byte(0x11))
            .with_chain_id(chain.into())
            .with_nonce(7)
            .with_gas_limit(21_000)
            .with_max_fee_per_gas(2_000_000_000)
            .with_max_priority_fee_per_gas(1_000_000_000)
            .build(&wallet)
            .await
            .unwrap();
        let signer = envelope
            .signature()
            .recover_address_from_prehash(&envelope.signature_hash())
            .unwrap();
        assert_eq!(signer, address);
    }
}
