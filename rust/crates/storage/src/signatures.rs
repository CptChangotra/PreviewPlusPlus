//! Signatures to use again (Swift: WorkspaceStore+Settings.swift).

use crate::{Result, Store};
use model::pdf::{NewSignature, SavedSignature};
use rusqlite::params;
use uuid::Uuid;

impl Store {
    /// The newest one first.
    pub fn signatures(&self) -> Result<Vec<SavedSignature>> {
        let connection = self.connection();
        let mut statement = connection.prepare("SELECT id, name, png FROM signatures ORDER BY number DESC")?;
        let rows = statement.query_map([], |row| {
            let id: String = row.get(0)?;
            Ok(SavedSignature { id: id.parse().unwrap_or_default(), name: row.get(1)?, png: row.get(2)? })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    pub fn add_signature(&self, NewSignature { name, png }: NewSignature) -> Result<SavedSignature> {
        let id = Uuid::new_v4();
        let sql = "INSERT INTO signatures (id, name, png) VALUES (?1, ?2, ?3)";
        self.connection().execute(sql, params![id.to_string(), name, png])?;
        Ok(SavedSignature { id, name, png })
    }

    pub fn delete_signature(&self, id: Uuid) -> Result<()> {
        self.connection().execute("DELETE FROM signatures WHERE id = ?1", [id.to_string()])?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_newest_signature_comes_first() {
        let store = Store::in_memory().unwrap();
        let add = |name: &str| store.add_signature(NewSignature { name: name.into(), png: "abc".into() }).unwrap();
        let (first, second) = (add("First"), add("Second"));
        assert_eq!(store.signatures().unwrap(), [second.clone(), first.clone()]);
        store.delete_signature(second.id).unwrap();
        assert_eq!(store.signatures().unwrap(), [first]);
    }
}
