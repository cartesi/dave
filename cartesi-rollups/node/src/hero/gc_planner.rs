//! Pure, actor-neutral cleanup planning over the recursive dispute tree.
//!
//! Match eliminability comes entirely from contract-authored schedules in the
//! event fold. Tournament eliminability remains the contract's current-state
//! decision and therefore uses one standing observation per reachable
//! tournament. The actor calls the planner only when the tick selected no Hero
//! action, and takes at most one cleanup request.

use std::collections::HashMap;

use alloy::primitives::Address;

use crate::tournament::{
    dispute::{Dispute, MatchStatus, Tournament},
    domain::{GcIntent, TournamentStanding},
};

/// Return the first cleanup currently known to be legal, a subtree's before
/// its parent's own: a deep deletion starts the windows (the child's
/// closure, its winner's carryover) that its ancestors wait on. When an
/// inner tournament is itself eliminable, its parent's action replaces all
/// cleanup inside that subtree.
pub fn plan_gc(
    dispute: &Dispute,
    standings: &HashMap<Address, TournamentStanding>,
    at: u64,
) -> Option<GcIntent> {
    plan_tournament(dispute.root(), standings, at)
}

fn plan_tournament(
    tournament: &Tournament,
    standings: &HashMap<Address, TournamentStanding>,
    at: u64,
) -> Option<GcIntent> {
    let subtrees = tournament.matches().find_map(|match_| {
        let MatchStatus::Inner { child } = match_.status() else {
            return None;
        };
        match standings.get(&child.address()) {
            Some(TournamentStanding::InnerEliminable { .. }) => Some(GcIntent::EliminateChild {
                parent_tournament: tournament.address(),
                child_tournament: child.address(),
            }),
            _ => plan_tournament(child, standings, at),
        }
    });
    subtrees.or_else(|| {
        tournament
            .matches()
            .find_map(|match_| match match_.status() {
                MatchStatus::Clocked { eliminable_at } | MatchStatus::Leaf { eliminable_at }
                    if at >= *eliminable_at =>
                {
                    Some(GcIntent::EliminateMatch {
                        tournament: tournament.address(),
                        match_id: match_.id(),
                    })
                }
                _ => None,
            })
    })
}

#[cfg(test)]
mod tests {
    use alloy::primitives::U256;

    use super::*;
    use crate::{
        merkle::Digest,
        tournament::{
            MatchID,
            dispute::{Event, EventKind},
            domain::{InnerEliminationReason, TournamentDescriptor, TournamentKind},
        },
    };

    fn address(byte: u8) -> Address {
        Address::repeat_byte(byte)
    }

    fn digest(byte: u8) -> Digest {
        Digest::new([byte; 32])
    }

    fn descriptor(byte: u8, level: u64, kind: TournamentKind) -> TournamentDescriptor {
        TournamentDescriptor::try_new(
            address(byte),
            level,
            kind,
            digest(90 + u8::try_from(level).unwrap()),
            U256::ZERO,
            0,
            4,
        )
        .unwrap()
    }

    fn event(tournament: Address, kind: EventKind) -> Event {
        Event { tournament, kind }
    }

    fn join(tournament: Address, root: Digest) -> Event {
        event(tournament, EventKind::CommitmentJoined { root })
    }

    fn pair(tournament: Address, one: Digest, two: Digest, at: u64) -> [Event; 2] {
        [
            join(tournament, two),
            event(
                tournament,
                EventKind::MatchCreated {
                    id: MatchID {
                        commitment_one: one,
                        commitment_two: two,
                    },
                    eliminable_at: at,
                },
            ),
        ]
    }

    fn active() -> TournamentStanding {
        TournamentStanding::MatchesActive {
            accepts_joins: true,
            candidate: None,
        }
    }

    #[test]
    fn inclusive_match_schedule_needs_no_point_read() {
        let root = address(1);
        let one = digest(1);
        let two = digest(2);
        let match_id = MatchID {
            commitment_one: one,
            commitment_two: two,
        };
        let dispute = Dispute::try_new(descriptor(1, 0, TournamentKind::Leaf))
            .unwrap()
            .apply_block([join(root, one)])
            .unwrap()
            .apply_block(pair(root, one, two, 10))
            .unwrap();
        let standings = HashMap::from([(root, active())]);

        assert_eq!(plan_gc(&dispute, &standings, 9), None);
        assert_eq!(
            plan_gc(&dispute, &standings, 10),
            Some(GcIntent::EliminateMatch {
                tournament: root,
                match_id,
            })
        );
    }

    #[test]
    fn a_subtree_is_cleaned_before_its_parent() {
        let root = address(1);
        let child = address(2);
        let shallow = MatchID {
            commitment_one: digest(1),
            commitment_two: digest(2),
        };
        let parent = MatchID {
            commitment_one: digest(3),
            commitment_two: digest(4),
        };
        let deep = MatchID {
            commitment_one: digest(5),
            commitment_two: digest(6),
        };

        let dispute = Dispute::try_new(descriptor(1, 0, TournamentKind::NonLeaf))
            .unwrap()
            .apply_block([join(root, shallow.commitment_one)])
            .unwrap()
            .apply_block(pair(
                root,
                shallow.commitment_one,
                shallow.commitment_two,
                5,
            ))
            .unwrap()
            .apply_block([join(root, parent.commitment_one)])
            .unwrap()
            .apply_block(pair(root, parent.commitment_one, parent.commitment_two, 5))
            .unwrap()
            .apply_block([event(
                root,
                EventKind::NewInnerTournament {
                    match_id_hash: parent.hash(),
                    child: descriptor(2, 1, TournamentKind::Leaf),
                },
            )])
            .unwrap()
            .apply_block([join(child, deep.commitment_one)])
            .unwrap()
            .apply_block(pair(child, deep.commitment_one, deep.commitment_two, 5))
            .unwrap();
        let standings = HashMap::from([(root, active()), (child, active())]);

        assert_eq!(
            plan_gc(&dispute, &standings, 5),
            Some(GcIntent::EliminateMatch {
                tournament: child,
                match_id: deep,
            })
        );
    }

    #[test]
    fn eliminable_child_replaces_its_subtree() {
        let root = address(1);
        let child = address(2);
        let parent = MatchID {
            commitment_one: digest(1),
            commitment_two: digest(2),
        };
        let dispute = Dispute::try_new(descriptor(1, 0, TournamentKind::NonLeaf))
            .unwrap()
            .apply_block([join(root, parent.commitment_one)])
            .unwrap()
            .apply_block(pair(root, parent.commitment_one, parent.commitment_two, 5))
            .unwrap()
            .apply_block([event(
                root,
                EventKind::NewInnerTournament {
                    match_id_hash: parent.hash(),
                    child: descriptor(2, 1, TournamentKind::Leaf),
                },
            )])
            .unwrap();
        let standings = HashMap::from([
            (root, active()),
            (
                child,
                TournamentStanding::InnerEliminable {
                    reason: InnerEliminationReason::NoCandidate,
                },
            ),
        ]);

        assert_eq!(
            plan_gc(&dispute, &standings, 5),
            Some(GcIntent::EliminateChild {
                parent_tournament: root,
                child_tournament: child,
            })
        );
    }
}
