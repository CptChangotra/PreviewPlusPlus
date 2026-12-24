//! How long to wait before a download tries to go on after the connection was lost.

use crate::UpdateError;
use std::time::Duration;

/// The seconds before each try. The last ones stay the same until the internet is back.
const DELAYS: [u64; 5] = [1, 2, 4, 8, 15];
/// After that many tries that reach GitHub but bring nothing, waiting does not help.
const FRUITLESS: usize = 5;

#[derive(Debug, Default)]
pub struct Patience {
    /// The most bytes there have been so far.
    best: u64,
    tries: usize,
    fruitless: usize,
}

impl Patience {
    /// The time until the next try. `None` if another one would not help.
    pub fn after(&mut self, error: &UpdateError, done: u64) -> Option<Duration> {
        if done > self.best {
            *self = Self { best: done, ..Self::default() };
        }
        match error {
            // For as long as it takes, because the user may be on a train.
            UpdateError::Unreachable => {}
            UpdateError::BrokeOff if self.fruitless < FRUITLESS => self.fruitless += 1,
            _ => return None,
        }
        let delay = DELAYS[self.tries.min(DELAYS.len() - 1)];
        self.tries += 1;
        Some(Duration::from_secs(delay))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn it_waits_for_the_internet_as_long_as_it_takes() {
        let mut patience = Patience::default();
        let mut wait = |done| patience.after(&UpdateError::Unreachable, done).map(|delay| delay.as_secs());
        let waits: Vec<_> = (0..100).map(|_| wait(0).unwrap()).collect();
        assert_eq!((&waits[..5], waits[99]), (&DELAYS[..], 15));
        assert_eq!(wait(7), Some(1), "it was back for a while");
    }

    #[test]
    fn it_gives_up_when_nothing_arrives() {
        let mut patience = Patience::default();
        for _ in 0..FRUITLESS {
            assert!(patience.after(&UpdateError::BrokeOff, 3).is_some());
        }
        assert!(patience.after(&UpdateError::BrokeOff, 3).is_none());
        assert!(patience.after(&UpdateError::BrokeOff, 4).is_some(), "a little further");
        assert!(patience.after(&UpdateError::WrongFile, 5).is_none());
        assert!(patience.after(&UpdateError::TooOften, 6).is_none());
    }
}
