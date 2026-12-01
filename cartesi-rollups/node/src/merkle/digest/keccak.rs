//! Keccak256 for the Digest type: the join of two digests.

use alloy::primitives::Keccak256;

use super::Digest;

impl Digest {
    /// Joins the current Digest with another Digest to create a new Digest.
    pub fn join(&self, digest: &Digest) -> Digest {
        let mut keccak = Keccak256::new();
        keccak.update(self.data);
        keccak.update(digest.data);
        Digest::from(keccak.finalize())
    }
}

#[cfg(test)]
mod tests {
    use super::Digest;
    use alloy::primitives::keccak256;

    #[test]
    fn test_join() {
        assert_eq!(
            Digest::from_digest_hex(
                "0x4441036546894c6fcf905b48b722f6b149ec0902955a6445c63cfec478568268"
            )
            .expect("invalid hex"),
            // cast keccak (cast concat-hex (cast keccak "minhas") (cast keccak "bananas"))
            Digest::from(keccak256("minhas")).join(&Digest::from(keccak256("bananas"))),
        );
    }
}
