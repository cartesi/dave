//! Actor-relative projection of one event-derived dispute.
//!
//! Events choose the Hero's local path and own match lifecycle. Pinned point
//! reads supply only current tournament standings and the action payload for
//! the engaged clocked or sealed-leaf match at each visited level; a delegated
//! level is answered from events. The resulting semantic path is
//! assembled from the leaf upward and retains local engine coordinates beside
//! it for later action fulfillment.

use std::collections::HashMap;

use alloy::primitives::Address;
use anyhow::{Context, Result};

use crate::{
    chain::{Chain, ChainHead},
    engine::{DisputeSource, Level, LevelCoords, Positioner, TournamentGeometry},
    merkle::Digest,
    tournament::{
        dispute::{CommitmentPosition, Dispute, Match, MatchStatus, Tournament},
        domain::{
            Engagement, LiveMatch, LocalCommitmentStanding, ParentLink, SemanticSnapshot,
            TournamentDescriptor, TournamentStanding,
        },
        observer::{check_candidate, read_match},
    },
};

/// What this node already committed to for the epoch, checked against the
/// chain before any action: a disagreement means the store or the
/// deployment is not the one the node settled, and acting would defend
/// the wrong computation. Neither is retryable: the Hero stops the node on a
/// root that starts elsewhere (`Hero::observe`), and context assembly panics
/// on a level that left the pinned table.
#[derive(Clone, Debug)]
pub struct EpochAnchors {
    pub initial_hash: Digest,
    pub geometry: TournamentGeometry,
}

/// The Hero's policy input plus the engine coordinates of each level on its
/// path. Coordinates stay outside [`SemanticSnapshot`]: they belong to action
/// fulfillment, not pure Hero policy. A level's descriptor and local
/// commitment are its snapshot's.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HeroContext {
    snapshot: SemanticSnapshot,
    coords: HashMap<Address, LevelCoords>,
}

impl HeroContext {
    #[cfg(test)]
    pub(crate) fn from_parts(
        snapshot: SemanticSnapshot,
        coords: impl IntoIterator<Item = (Address, LevelCoords)>,
    ) -> Self {
        Self {
            snapshot,
            coords: coords.into_iter().collect(),
        }
    }

    /// Project the Hero's one local path at a caller-supplied chain head.
    #[allow(clippy::too_many_arguments)]
    pub async fn assemble(
        chain: &Chain,
        head: ChainHead,
        epoch: u64,
        anchors: &EpochAnchors,
        dispute: &Dispute,
        standings: &HashMap<Address, TournamentStanding>,
        source: &mut DisputeSource<Positioner>,
    ) -> Result<Self> {
        let mut path = Vec::new();
        let mut levels = HashMap::new();
        let mut tournament = dispute.root();
        let mut parent = None;

        loop {
            let descriptor = tournament.descriptor();
            let address = descriptor.address();
            let standing = *standings
                .get(&address)
                .expect("standings and the path come from one Dispute, every tournament read");
            check_pinned_level(descriptor, &anchors.geometry);
            // Alignment is asserted, not checked: the root starts at cycle 0
            // (the trusted factory), each child sits on one of its parent's
            // leaves (the observer), and the pinned table tiles, so a child's
            // span is one parent leaf.
            let coords = LevelCoords::new(
                epoch,
                descriptor.base_cycle(),
                descriptor.log2_stride(),
                descriptor.height().get(),
            );
            let local_commitment = super::machine_work(|| source.node(&coords.root()))
                .with_context(|| format!("compute the local commitment of tournament {address}"))?;

            let (local_standing, next) = match tournament.position(&local_commitment) {
                CommitmentPosition::NotJoined => (LocalCommitmentStanding::NotJoined, None),
                CommitmentPosition::Candidate { .. } => {
                    // Guard against a provider omission outside the trust model.
                    // This call-site has no direct regression; the pure check
                    // and refold do.
                    check_candidate(address, local_commitment, standing)?;
                    (LocalCommitmentStanding::Candidate, None)
                }
                CommitmentPosition::Eliminated { reason, .. } => {
                    (LocalCommitmentStanding::Eliminated { reason }, None)
                }
                CommitmentPosition::Engaged { match_, side, .. } => {
                    // For a delegated match this bounds the child by its parent
                    // before the next iteration computes the child's commitment;
                    // that ordering is what keeps a lying child out of the engine.
                    let live = read_engaged_match(chain, tournament, match_, head).await?;
                    let engagement = Engagement::new(match_.id(), side, live);

                    let next = match match_.status() {
                        // The next level is this match's delegated child, the
                        // one read_match returned as AwaitingChild, and its
                        // link names this level's tournament and commitment.
                        // The planner and preparation rely on that pairing (a
                        // propagation's parent and child) without checking it.
                        MatchStatus::Inner { child } => {
                            let link = ParentLink::new(address, local_commitment);
                            Some((child.as_ref(), link))
                        }
                        MatchStatus::Clocked { .. } | MatchStatus::Leaf { .. } => None,
                        MatchStatus::Resolved { .. } => {
                            unreachable!("an engaged commitment has a live match")
                        }
                    };
                    (LocalCommitmentStanding::Engaged(engagement), next)
                }
            };

            levels.insert(address, coords);
            path.push(PathLevel {
                descriptor,
                standing,
                local_commitment,
                local_standing,
                parent,
            });

            let Some((child, link)) = next else {
                break;
            };
            tournament = child;
            parent = Some(link);
        }

        Ok(Self {
            snapshot: assemble_snapshots(path),
            coords: levels,
        })
    }

    pub const fn snapshot(&self) -> &SemanticSnapshot {
        &self.snapshot
    }

    /// Find one tournament on the retained local path.
    pub fn snapshot_at(&self, tournament: Address) -> Option<&SemanticSnapshot> {
        let mut snapshot = &self.snapshot;
        loop {
            if snapshot.descriptor().address() == tournament {
                return Some(snapshot);
            }
            snapshot = snapshot.child()?;
        }
    }

    pub fn coords(&self, tournament: &Address) -> Option<&LevelCoords> {
        self.coords.get(tournament)
    }
}

/// Reads the engaged match, naming it on failure. The cause stays in the
/// error's chain, where the reader looks for a contradiction of Solid
/// (`StateReader::forget_contradicted_solid`).
pub(crate) async fn read_engaged_match(
    chain: &Chain,
    tournament: &Tournament,
    match_: &Match,
    head: ChainHead,
) -> Result<LiveMatch> {
    read_match(chain, tournament, match_, head)
        .await
        .with_context(|| {
            format!(
                "read match {} in tournament {}",
                match_.id_hash(),
                tournament.descriptor().address()
            )
        })
}

#[derive(Clone, Copy)]
struct PathLevel {
    descriptor: TournamentDescriptor,
    standing: TournamentStanding,
    local_commitment: Digest,
    local_standing: LocalCommitmentStanding,
    parent: Option<ParentLink>,
}

fn assemble_snapshots(path: Vec<PathLevel>) -> SemanticSnapshot {
    let mut child = None;
    for level in path.into_iter().rev() {
        child = Some(SemanticSnapshot::new(
            level.descriptor,
            level.standing,
            level.local_commitment,
            level.local_standing,
            level.parent,
            child,
        ));
    }
    child.expect("every Dispute has a root tournament")
}

/// Every tournament must run its level exactly as the pinned table says:
/// the stored window roots and settlement hash were built for that table.
/// Table stability is a trust assumption of the parameters provider, so a
/// change is an invariant violation, not a retryable error.
fn check_pinned_level(descriptor: TournamentDescriptor, geometry: &TournamentGeometry) {
    let observed = Level {
        log2_stride: descriptor.log2_stride(),
        height: descriptor.height().get(),
    };
    let pinned = usize::try_from(descriptor.level())
        .ok()
        .and_then(|level| geometry.levels().get(level));
    assert!(
        pinned == Some(&observed),
        "tournament {} runs level {} as stride 2^{}, height {}, which the pinned \
         tournament table does not (invariant violation, not retryable)",
        descriptor.address(),
        descriptor.level(),
        observed.log2_stride,
        observed.height,
    );
}

#[cfg(test)]
mod tests {
    use alloy::primitives::U256;

    use super::*;
    use crate::tournament::{
        MatchID,
        domain::{LiveMatch, LiveMatchState, MatchSide, TimeoutDisposition, TournamentKind},
    };

    const ROOT: Address = Address::new([0x11; 20]);
    const CHILD: Address = Address::new([0x22; 20]);

    fn digest(byte: u8) -> Digest {
        Digest::new([byte; 32])
    }

    fn descriptor(
        address: Address,
        level: u64,
        kind: TournamentKind,
        initial_hash: Digest,
        base_cycle: u64,
        log2_stride: u64,
        height: u64,
    ) -> TournamentDescriptor {
        TournamentDescriptor::try_new(
            address,
            level,
            kind,
            initial_hash,
            U256::from(base_cycle),
            log2_stride,
            height,
        )
        .unwrap()
    }

    #[test]
    fn levels_must_run_as_the_pinned_table_says() {
        let pinned = TournamentGeometry::two_level();
        let root = descriptor(ROOT, 0, TournamentKind::NonLeaf, digest(1), 0, 38, 54);
        let leaf = descriptor(CHILD, 1, TournamentKind::Leaf, digest(2), 0, 0, 38);
        check_pinned_level(root, &pinned);
        check_pinned_level(leaf, &pinned);
    }

    #[test]
    #[should_panic(expected = "runs level 0 as stride 2^44, height 48")]
    fn a_level_off_the_pinned_table_is_fatal() {
        // A three-level root is not the pinned two-level one.
        let root = descriptor(ROOT, 0, TournamentKind::NonLeaf, digest(1), 0, 44, 48);
        check_pinned_level(root, &TournamentGeometry::two_level());
    }

    #[test]
    #[should_panic(expected = "runs level 2 as stride 2^0, height 38")]
    fn a_level_the_pinned_table_lacks_is_fatal() {
        let deeper = descriptor(CHILD, 2, TournamentKind::Leaf, digest(2), 0, 0, 38);
        check_pinned_level(deeper, &TournamentGeometry::two_level());
    }

    #[test]
    fn snapshot_path_is_built_from_leaf_to_root() {
        let root_descriptor = descriptor(ROOT, 0, TournamentKind::NonLeaf, digest(1), 0, 3, 4);
        let child_descriptor = descriptor(CHILD, 1, TournamentKind::Leaf, digest(2), 0, 0, 3);
        let parent_match = MatchID {
            commitment_one: digest(3),
            commitment_two: digest(4),
        };
        let parent = ParentLink::new(ROOT, digest(3));
        let engagement = Engagement::new(
            parent_match,
            MatchSide::One,
            LiveMatch::new(
                LiveMatchState::AwaitingChild(CHILD),
                TimeoutDisposition::None,
            ),
        );

        let root = PathLevel {
            descriptor: root_descriptor,
            standing: TournamentStanding::MatchesActive {
                accepts_joins: false,
                candidate: None,
            },
            local_commitment: digest(3),
            local_standing: LocalCommitmentStanding::Engaged(engagement),
            parent: None,
        };

        let child = PathLevel {
            descriptor: child_descriptor,
            standing: TournamentStanding::AwaitingClosure,
            local_commitment: digest(5),
            local_standing: LocalCommitmentStanding::Candidate,
            parent: Some(parent),
        };

        let snapshot = assemble_snapshots(vec![root, child]);
        assert_eq!(snapshot.descriptor().address(), ROOT);
        assert!(snapshot.parent().is_none());
        let child = snapshot.child().unwrap();
        assert_eq!(child.descriptor().address(), CHILD);
        assert_eq!(child.parent(), Some(parent));
        assert!(child.child().is_none());
    }
}
